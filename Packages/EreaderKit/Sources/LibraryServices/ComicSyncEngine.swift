import BookStorage
import Core
import EPUBMetadata
import Foundation
import Persistence
import RemoteSources

/// Brings the Comics tab in line with each linked comics folder. Like `SyncEngine` for books, it only uses
/// `RemoteSource`, never deletes a chapter that left its folder, and runs one sync at a time.
/// See docs/COMICS.md#sync.
///
/// For each source in turn: list the CBZ files, group them into comics and apply the changes in one transaction,
/// save the cursor, then read a cover for each comic whose first chapter is new or changed. A cover that can't be
/// read doesn't hold anything back: the comic is listed without it, and the next sync tries again.
public actor ComicSyncEngine: LibrarySyncing {
    let comics: any ComicRepository
    let sources: any LibrarySourceRepository
    let files: BookFileStore
    let retry: RetryPolicy
    let now: @Sendable () -> Date
    private var activeSync: Task<[LibrarySource.ID: SyncOutcome], Never>?

    /// `sources` holds the linked comics folders (`DatabaseRepositories.comicSources`).
    public init(
        comics: any ComicRepository,
        sources: any LibrarySourceRepository,
        files: BookFileStore,
        retry: RetryPolicy = .standard,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.comics = comics
        self.sources = sources
        self.files = files
        self.retry = retry
        self.now = now
    }

    public nonisolated func run(_ targets: [SyncTarget]) -> AsyncStream<SyncProgress> {
        AsyncStream { continuation in
            let task = Task {
                _ = try? await self.sync(targets) { continuation.yield($0) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Syncs the targets one after another. One source failing doesn't stop the others.
    /// Throws `SyncEngineError.alreadySyncing` if a sync is running. Cancelling the calling task cancels the sync.
    @discardableResult
    public func sync(
        _ targets: [SyncTarget],
        progress: @escaping @Sendable (SyncProgress) -> Void = { _ in }
    ) async throws -> [LibrarySource.ID: SyncOutcome] {
        // Registered before any suspension, so a second call or `cancelAndWait()` always sees it.
        guard activeSync == nil else { throw SyncEngineError.alreadySyncing }
        let task = Task { await self.syncAll(targets, progress: progress) }
        activeSync = task
        defer { activeSync = nil }
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    public func cancelAndWait() async {
        guard let activeSync else { return }
        activeSync.cancel()
        _ = await activeSync.value
    }

    private func syncAll(
        _ targets: [SyncTarget],
        progress report: @escaping @Sendable (SyncProgress) -> Void
    ) async -> [LibrarySource.ID: SyncOutcome] {
        var outcomes: [LibrarySource.ID: SyncOutcome] = [:]
        for target in targets {
            if Task.isCancelled {
                outcomes[target.source.id] = .cancelled
                continue
            }
            // Use the saved row: the caller's copy may hold an old cursor, and the source may be unlinked.
            guard let source = try? await sources.source(id: target.source.id) else { continue }
            var progress = SyncProgress(sourceId: source.id, kind: source.kind, phase: .listing)
            report(progress)
            let outcome = await sync(source, using: target.remote, progress: &progress, report: report)
            progress.phase = .finished(outcome)
            report(progress)
            outcomes[source.id] = outcome
        }
        return outcomes
    }

    private func sync(
        _ source: LibrarySource,
        using remote: any RemoteSource,
        progress: inout SyncProgress,
        report: @Sendable (SyncProgress) -> Void
    ) async -> SyncOutcome {
        do {
            let root = RemoteFolder(id: source.rootId ?? "", name: "", displayPath: source.rootDisplayPath)
            let cursor = source.syncCursor.map(SyncCursor.init)
            let listing = try await retry.run {
                try await Listing.collect(remote.enumerateFiles(under: root, since: cursor))
            }
            progress.found = listing.upserts.count

            let changes = Self.comicListing(listing, root: source.rootDisplayPath)
            for chapter in try await comics.applyListing(changes, source: source, at: now()) {
                // A re-attached download can be fetched again, so it leaves device backups once more.
                if let path = chapter.localFilePath { try? files.setExcludedFromBackup(true, bookPath: path) }
            }
            // Everything listed is saved, and which covers are due is worked out from the database, so the next sync
            // can start here whatever happens to the covers.
            try await sources.recordSyncSuccess(id: source.id, cursor: listing.cursor.rawValue, at: now())

            try await readCovers(source, from: remote, progress: &progress, report: report)
            try Task.checkCancellation()
            return .synced
        } catch {
            if Task.isCancelled || error is CancellationError { return .cancelled }
            if case RemoteSourceError.needsRelink = error {
                try? await sources.recordSyncFailure(
                    id: source.id,
                    status: .needsRelink,
                    message: SyncMessages.needsRelink
                )
                return .needsRelink
            }
            let message = SyncMessages.message(for: error)
            try? await sources.recordSyncFailure(id: source.id, status: .error, message: message)
            return .failed(message: message)
        }
    }

    /// Places each listed file in its comic.
    static func comicListing(_ listing: Listing, root: String) -> ComicListing {
        ComicListing(
            isFull: listing.isFull,
            chapters: listing.upserts.values.compactMap { file in
                ComicPath(path: file.displayPath, root: root).map { place in
                    ListedChapter(
                        remoteId: file.remoteId,
                        remotePath: file.displayPath,
                        remoteVersion: file.version,
                        remoteModifiedAt: file.modifiedAt,
                        fileSize: file.size,
                        place: place
                    )
                }
            },
            removed: listing.removed
        )
    }

    // MARK: Covers

    private enum CoverOutcome: Sendable {
        case saved
        case unreadable
        case failed
    }

    private func readCovers(
        _ source: LibrarySource,
        from remote: any RemoteSource,
        progress: inout SyncProgress,
        report: @Sendable (SyncProgress) -> Void
    ) async throws {
        var pending = try await comics.comicsNeedingCover(inSource: source.id)[...]
        progress.toProcess = pending.count
        progress.phase = .fetchingMetadata
        report(progress)
        guard !pending.isEmpty else { return }

        let (comics, files, retry) = (comics, files, retry)
        try await withThrowingTaskGroup(of: CoverOutcome.self) { group in
            for _ in 0..<min(SyncEngine.metadataConcurrency(for: source.kind), pending.count) {
                let job = pending.removeFirst()
                group.addTask {
                    try await Self.readCover(job, from: remote, comics: comics, files: files, retry: retry)
                }
            }
            while let outcome = try await group.next() {
                progress.processed += 1
                switch outcome {
                case .saved: break
                case .unreadable: progress.unreadable += 1
                case .failed: progress.errors += 1
                }
                report(progress)
                if let job = pending.popFirst() {
                    group.addTask {
                        try await Self.readCover(job, from: remote, comics: comics, files: files, retry: retry)
                    }
                }
            }
        }
    }

    /// Reads one comic's cover and saves it. Throws only for errors that stop the whole sync: cancellation and lost
    /// access.
    @concurrent
    private static func readCover(
        _ job: ComicCoverJob,
        from remote: any RemoteSource,
        comics: any ComicRepository,
        files: BookFileStore,
        retry: RetryPolicy
    ) async throws -> CoverOutcome {
        let file = job.chapter.remoteFile
        let jpeg: Data?
        do {
            jpeg = try await retry.run { try await coverImage(of: file, chapter: job.chapter, from: remote, in: files) }
        } catch let error as RemoteSourceError where error == .needsRelink {
            throw error
        } catch is EPUBMetadataError {
            // Not a CBZ, whatever its name says. It isn't read again until the file changes.
            jpeg = nil
        } catch {
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            return .failed
        }

        // A new name each time: covers are cached in memory by path.
        let path = jpeg.flatMap { try? files.saveCover($0, bookId: "comic-\(UUID().uuidString)") }
        if jpeg != nil, path == nil { return .failed }
        do {
            let replaced = try await comics.saveCover(path, version: job.chapter.coverVersion, forComic: job.comic.id)
            if let replaced { try? files.removeCover(atPath: replaced) }
        } catch {
            if let path { try? files.removeCover(atPath: path) }
            return .failed
        }
        return path == nil ? .unreadable : .saved
    }

    /// From the downloaded copy if it's current; otherwise ranged reads where the provider supports them; otherwise
    /// (iCloud) a temporary copy.
    @concurrent
    private static func coverImage(
        of file: RemoteFile,
        chapter: ComicChapter,
        from remote: any RemoteSource,
        in files: BookFileStore
    ) async throws -> Data? {
        if let path = chapter.localFilePath, !chapter.isDownloadStale {
            if let cover = try? await ComicCoverReader.read(fileAt: files.url(forBookPath: path)) { return cover }
        }
        if let reader = remote.byteRangeReader(for: file) {
            return try await ComicCoverReader.read(remote: reader) { destination in
                try await remote.download(file, to: destination, progress: { _ in })
            }
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "sync-\(UUID().uuidString)",
            isDirectory: true
        )
        // The chapter's copy inherits the directory's protection class.
        try FileProtection.createDirectory(at: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let copy = directory.appendingPathComponent("chapter.cbz")
        try await remote.download(file, to: copy, progress: { _ in })
        return try await ComicCoverReader.read(fileAt: copy)
    }
}

extension ComicChapter {
    /// The file the last sync saw for this chapter.
    var remoteFile: RemoteFile {
        RemoteFile(
            remoteId: remoteId,
            displayPath: remotePath,
            name: String(remotePath.split(separator: "/").last ?? Substring(remotePath)),
            size: fileSize,
            version: remoteVersion,
            modifiedAt: remoteModifiedAt
        )
    }
}
