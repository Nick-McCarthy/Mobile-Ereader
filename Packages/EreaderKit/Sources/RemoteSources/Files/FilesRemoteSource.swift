import Core
import Foundation

/// Shows the system folder picker. The app provides the iOS implementation (a
/// `UIDocumentPickerViewController` for `.folder`); tests provide a fixed URL.
public protocol FolderPicking: Sendable {
    /// The folder the user picked. Throws `RemoteSourceError.cancelled` if they back out.
    @MainActor func pickFolder() async throws -> URL
}

/// The "iCloud Drive / Files" source: a folder the user picked in the Files picker, which may belong to
/// iCloud Drive or any other file provider. No sign-in; access is kept with a bookmark.
/// See docs/REMOTE_SOURCES.md#icloud-drive--files-specifics.
///
/// Remote ids and folder ids are paths relative to the picked folder. Every listing is a full one, so the
/// stream always starts with `.reset`.
public actor FilesRemoteSource: RemoteSource {
    public nonisolated let kind = SourceKind.iCloud

    /// Bookmark of the picked folder, for `library_source.rootBookmark`. Set by `link()`, refreshed when
    /// the system reports it stale, and cleared by `unlink()`; save it after each of those.
    public private(set) var bookmark: Data?
    private let picker: (any FolderPicking)?

    private nonisolated let content: LibraryContent

    public init(bookmark: Data?, content: LibraryContent = .books, picker: (any FolderPicking)? = nil) {
        self.bookmark = bookmark
        self.content = content
        self.picker = picker
    }

    // MARK: Linking

    /// Shows the folder picker and keeps a bookmark to the chosen folder. The account label is its name.
    public func link() async throws -> LinkedAccount {
        guard let picker else { throw RemoteSourceError.cancelled }
        let url = try await picker.pickFolder()
        try link(folderAt: url)
        return LinkedAccount(label: url.lastPathComponent)
    }

    /// Keeps a bookmark to `url`, a folder from the picker (still security-scoped).
    public func link(folderAt url: URL) throws {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard FilesListing.isDirectory(url) else { throw RemoteSourceError.notFound }
        bookmark = try url.bookmarkData()
    }

    /// Forgets the folder. The folder and its files are not touched.
    public func unlink() {
        bookmark = nil
    }

    // MARK: Listing

    public func listFolders(in folder: RemoteFolder?) throws -> [RemoteFolder] {
        try withRoot { root in
            let parentId = folder?.id ?? ""
            let parent = try FilesListing.url(for: parentId, in: root)
            guard FilesListing.isDirectory(parent) else { throw RemoteSourceError.notFound }
            return try FilesListing.subfolders(of: parent, id: parentId, rootName: root.lastPathComponent)
        }
    }

    public nonisolated func enumerateFiles(
        under root: RemoteFolder,
        since cursor: SyncCursor?
    ) -> RemoteChangeStream {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let rootURL = try await self.resolveRoot()
                    try await Self.walk(rootURL, from: root, listing: self.content.fileExtension, into: continuation)
                    continuation.yield(.cursor(SyncCursor("files:\(Int(Date().timeIntervalSince1970))")))
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: RemoteSourceError.cancelled)
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Lists the folder off the actor, so a long walk doesn't hold up linking or downloads, yielding each
    /// book as it is found (finding F-C1).
    @concurrent
    private static func walk(
        _ root: URL,
        from folder: RemoteFolder,
        listing fileExtension: String,
        into continuation: AsyncThrowingStream<RemoteChange, any Error>.Continuation
    ) async throws {
        try withAccess(to: root) { root in
            let start = try FilesListing.url(for: folder.id, in: root)
            guard FilesListing.isDirectory(start) else { throw RemoteSourceError.notFound }
            continuation.yield(.reset)
            try FilesListing.files(withExtension: fileExtension, under: start, root: root) {
                _ = continuation.yield(.upsert($0))
            }
        }
    }

    // MARK: Reading

    /// Files are read whole: `download` makes the provider fetch the file.
    public nonisolated func byteRangeReader(for file: RemoteFile) -> (any ByteRangeReading)? {
        nil
    }

    /// Copies the file to `destination` with a coordinated read, which makes iCloud (or another provider)
    /// fetch it first. If it wasn't on the device before, it is evicted again afterwards so syncing
    /// metadata doesn't fill the device; the app's own copy at `destination` is unaffected.
    public func download(
        _ file: RemoteFile,
        to destination: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let root = try resolveRoot()
        let accessing = root.startAccessingSecurityScopedResource()
        defer { if accessing { root.stopAccessingSecurityScopedResource() } }

        let source = try FilesListing.url(for: file.remoteId, in: root)
        let placeholder = FilesListing.placeholderURL(for: source)
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: source.path) || fileManager.fileExists(atPath: placeholder.path) else {
            throw RemoteSourceError.notFound
        }
        let wasLocal = FilesListing.isDownloaded(source)
        progress(0)
        try await Self.coordinatedCopy(from: source, to: destination)
        if !wasLocal {
            try? fileManager.evictUbiquitousItem(at: source)
        }
        progress(1)
    }

    /// A coordinated read waits for iCloud to download the file, which never happens offline. Cancelling the task
    /// (tapping the book again) cancels the coordinator, which then calls back with an error, so the wait ends
    /// (P6.3).
    private static func coordinatedCopy(from source: URL, to destination: URL) async throws {
        let intent = NSFileAccessIntent.readingIntent(with: source, options: .withoutChanges)
        let queue = OperationQueue()
        let coordinator = CancellableCoordinator()
        do {
            try await withTaskCancellationHandler {
                // A coordinator cancelled before its read starts doesn't stop that read, so check first.
                try Task.checkCancellation()
                try await coordinatedCopy(
                    intent: intent,
                    to: destination,
                    coordinator: coordinator.coordinator,
                    queue: queue
                )
            } onCancel: {
                coordinator.coordinator.cancel()
            }
        } catch {
            // The coordinator reports a cancelled read as a Cocoa error; callers look for `CancellationError`.
            if Task.isCancelled { throw CancellationError() }
            throw error
        }
    }

    private static func coordinatedCopy(
        intent: NSFileAccessIntent,
        to destination: URL,
        coordinator: NSFileCoordinator,
        queue: OperationQueue
    ) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            coordinator.coordinate(with: [intent], queue: queue) { error in
                if let error {
                    continuation.resume(throwing: Self.mapped(error))
                    return
                }
                do {
                    let fileManager = FileManager.default
                    if fileManager.fileExists(atPath: destination.path) {
                        try fileManager.removeItem(at: destination)
                    }
                    try fileManager.copyItem(at: intent.url, to: destination)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: Self.mapped(error))
                }
            }
        }
    }

    /// Holds a coordinator for a cancellation handler. `NSFileCoordinator.cancel()` may be called from any
    /// thread, which is what makes the unchecked `Sendable` sound.
    private final class CancellableCoordinator: @unchecked Sendable {
        let coordinator = NSFileCoordinator()
    }

    private static func mapped(_ error: any Error) -> any Error {
        let nsError = error as NSError
        let missing = [NSFileNoSuchFileError, NSFileReadNoSuchFileError]
        if nsError.domain == NSCocoaErrorDomain, missing.contains(nsError.code) { return RemoteSourceError.notFound }
        return error
    }

    // MARK: Folder access

    /// Runs `body` with the picked folder's URL while its security scope is open.
    private func withRoot<T>(_ body: (URL) throws -> T) throws -> T {
        try Self.withAccess(to: try resolveRoot(), body)
    }

    /// Runs `body` inside the folder's security scope. A folder that has gone away needs re-linking.
    private static func withAccess<T>(to root: URL, _ body: (URL) throws -> T) throws -> T {
        let accessing = root.startAccessingSecurityScopedResource()
        defer { if accessing { root.stopAccessingSecurityScopedResource() } }
        guard FilesListing.isDirectory(root) else { throw RemoteSourceError.needsRelink }
        return try body(root)
    }

    /// Resolves the bookmark, re-creating it if stale. A missing or broken bookmark means re-link.
    private func resolveRoot() throws -> URL {
        guard let bookmark else { throw RemoteSourceError.needsRelink }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale) else {
            throw RemoteSourceError.needsRelink
        }
        if isStale {
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            if let fresh = try? url.bookmarkData() { self.bookmark = fresh }
        }
        return url
    }
}
