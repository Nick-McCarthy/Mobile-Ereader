import BookStorage
import Core
import Foundation
import Persistence
import RemoteSources

/// Downloads comic chapters on demand and removes them again. See docs/COMICS.md#downloads.
///
/// The file is written to `Comics/<chapterId>.partial`, its size checked against the last sync, then renamed to
/// `<chapterId>.cbz` with Data Protection and backup exclusion. A chapter is downloaded when the database has its
/// path; a running download is known only here (`observeProgress()`), so one cut short by the app closing leaves
/// nothing to repair. A second request for a chapter already downloading joins the first.
public actor ComicDownloadManager {
    let comics: any ComicRepository
    let sources: any LibrarySourceRepository
    let files: BookFileStore
    let retry: RetryPolicy
    let remote: @Sendable (LibrarySource) -> (any RemoteSource)?
    private var tasks: [ComicChapter.ID: Task<ComicChapter, any Error>] = [:]
    private let progressCenter = DownloadProgressCenter()

    /// `sources` holds the linked comics folders; `remote` gives a source's adapter, or nil if this version can't
    /// read it (`BookSources.remote(for:)`).
    public init(
        comics: any ComicRepository,
        sources: any LibrarySourceRepository,
        files: BookFileStore,
        retry: RetryPolicy = .standard,
        remote: @escaping @Sendable (LibrarySource) -> (any RemoteSource)?
    ) {
        self.comics = comics
        self.sources = sources
        self.files = files
        self.retry = retry
        self.remote = remote
    }

    /// The progress (0…1) of every running download, now and after each change.
    public nonisolated func observeProgress() -> AsyncStream<[ComicChapter.ID: Double]> {
        progressCenter.stream()
    }

    /// The chapter with a file to read, downloading it if it has none or (if possible) if it's out of date. An
    /// out-of-date copy is returned as it is when the new one can't be fetched, so it still reads offline.
    /// Throws `BookOpenError` or `CancellationError`.
    public func readyToRead(_ chapterId: ComicChapter.ID) async throws -> ComicChapter {
        do {
            guard let chapter = try await comics.chapter(id: chapterId) else { throw BookOpenError.notDownloadable }
            let hasFile = hasReadableFile(chapter)
            if hasFile, !chapter.isDownloadStale { return chapter }
            do {
                return try await download(chapterId)
            } catch {
                if hasFile, !(error is CancellationError), !Task.isCancelled { return chapter }
                throw error
            }
        } catch {
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            throw BookOpenError.from(error)
        }
    }

    /// Downloads the chapter and returns it as saved. One that is downloaded and up to date is returned as it is.
    /// Cancelling the calling task cancels the download.
    @discardableResult
    public func download(_ chapterId: ComicChapter.ID) async throws -> ComicChapter {
        if let running = tasks[chapterId] { return try await running.value }
        // Registered before anything suspends, so a call that arrives meanwhile joins this download.
        let task = Task { try await self.run(chapterId) }
        tasks[chapterId] = task
        defer { tasks[chapterId] = nil }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    public func cancel(_ chapterId: ComicChapter.ID) {
        tasks[chapterId]?.cancel()
    }

    /// Cancels these chapters' downloads and waits until each has stopped.
    public func cancelAndWait(_ chapterIds: [ComicChapter.ID]) async {
        for chapterId in chapterIds {
            guard let running = tasks[chapterId] else { continue }
            running.cancel()
            _ = try? await running.value
        }
    }

    public func cancelAllAndWait() async {
        await cancelAndWait(Array(tasks.keys))
    }

    /// Deletes the chapter's downloaded file (cancelling a running download first). A detached chapter can't be
    /// downloaded again, so it is removed with its file, and its comic with its last chapter; the UI must have asked
    /// first.
    public func removeDownload(_ chapterId: ComicChapter.ID) async throws {
        await cancelAndWait([chapterId])
        guard let path = try await comics.chapter(id: chapterId)?.localFilePath else { return }
        // The database first, so it never points at a file that's gone.
        let removedComic = try await comics.removeDownload(chapterId)
        try? files.removeBook(atPath: path)
        if let cover = removedComic?.coverPath { try? files.removeCover(atPath: cover) }
    }

    /// Removes every chapter's download, for Settings › Storage. Carries on past a failure and throws the first one
    /// at the end.
    public func removeAllDownloads() async throws {
        await cancelAllAndWait()
        var firstError: (any Error)?
        for download in try await comics.downloads() {
            do {
                try await removeDownload(download.chapter.id)
            } catch {
                firstError = firstError ?? error
            }
        }
        if let firstError { throw firstError }
    }

    private func hasReadableFile(_ chapter: ComicChapter) -> Bool {
        guard let path = chapter.localFilePath else { return false }
        return FileManager.default.isReadableFile(atPath: files.url(forBookPath: path).path(percentEncoded: false))
    }

    private func run(_ chapterId: ComicChapter.ID) async throws -> ComicChapter {
        guard let chapter = try await comics.chapter(id: chapterId),
            let comic = try await comics.comic(id: chapter.comicId)
        else { throw BookOpenError.notDownloadable }
        if hasReadableFile(chapter), !chapter.isDownloadStale { return chapter }
        guard let sourceId = comic.sourceId else {
            throw chapter.isDownloaded ? BookOpenError.fileMissing : BookOpenError.notDownloadable
        }
        guard let source = try await sources.source(id: sourceId), let remote = remote(source) else {
            throw BookOpenError.notDownloadable
        }
        return try await Self.fetch(
            chapter, from: remote, comics: comics, files: files, retry: retry, progress: progressCenter)
    }

    @concurrent
    private static func fetch(
        _ chapter: ComicChapter,
        from remote: any RemoteSource,
        comics: any ComicRepository,
        files: BookFileStore,
        retry: RetryPolicy,
        progress center: DownloadProgressCenter
    ) async throws -> ComicChapter {
        center.update(chapter.id, 0)
        defer { center.finish(chapter.id) }
        let file = chapter.remoteFile
        let partial = try files.partialDownloadURL(chapterId: chapter.id)
        defer { try? FileManager.default.removeItem(at: partial) }
        try? FileManager.default.removeItem(at: partial)
        try await retry.run {
            try await remote.download(file, to: partial) { center.update(chapter.id, min(max($0, 0), 1)) }
        }
        try Task.checkCancellation()
        let actual = BookFileStore.size(of: partial)
        if let expected = file.size, actual != expected {
            throw DownloadError.sizeMismatch(expected: expected, actual: actual)
        }
        let path = try files.commitDownload(from: partial, chapterId: chapter.id)
        // In a task of its own: once the file is in place it's recorded even if the download is cancelled now, and
        // GRDB refuses to write from a cancelled task.
        let saved = try await Task {
            try await comics.saveDownload(chapter.id, path: path, version: file.version)
        }.value
        guard let saved else {
            // The chapter was removed meanwhile.
            try? files.removeBook(atPath: path)
            throw BookOpenError.notDownloadable
        }
        return saved
    }
}
