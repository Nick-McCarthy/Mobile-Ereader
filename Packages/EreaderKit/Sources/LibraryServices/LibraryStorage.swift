import BookStorage
import Core
import Foundation
import Persistence

/// What the library's files take up, for Settings › Storage (P4.4).
public struct StorageSummary: Equatable, Sendable {
    /// Remote books with a downloaded file, and those files' total size.
    public var downloadedBooks: Int
    public var downloadsBytes: Int64
    /// Of the downloaded books, those whose source was unlinked: their file is the only copy, so removing
    /// downloads removes them from the library too. See docs/REMOTE_SOURCES.md#unlinking--detached-books.
    public var detachedBooks: Int
    /// Books imported from Files, kept only on this device, and their total size.
    public var importedBooks: Int
    public var importedBytes: Int64

    public init(
        downloadedBooks: Int = 0,
        downloadsBytes: Int64 = 0,
        detachedBooks: Int = 0,
        importedBooks: Int = 0,
        importedBytes: Int64 = 0
    ) {
        self.downloadedBooks = downloadedBooks
        self.downloadsBytes = downloadsBytes
        self.detachedBooks = detachedBooks
        self.importedBooks = importedBooks
        self.importedBytes = importedBytes
    }
}

/// What *Remove All Downloads* did.
public struct RemoveAllDownloadsOutcome: Equatable, Sendable {
    /// Downloads deleted; the books stay and can be downloaded again.
    public var removed: Int
    /// Detached books removed from the library with their file.
    public var removedFromLibrary: Int

    public init(removed: Int = 0, removedFromLibrary: Int = 0) {
        self.removed = removed
        self.removedFromLibrary = removedFromLibrary
    }
}

/// Settings › Storage (P4.4): the space books take up, and *Remove All Downloads*.
public struct LibraryStorage: Sendable {
    let books: any BookRepository
    let files: BookFileStore
    let downloads: DownloadManager

    public init(books: any BookRepository, files: BookFileStore, downloads: DownloadManager) {
        self.books = books
        self.files = files
        self.downloads = downloads
    }

    /// Measures the files of `books` (from `BookRepository.observeLibrary`, so the screen stays current). A file
    /// that can't be read counts as zero bytes. Reads file sizes, so call it off the main actor.
    public static func summary(of books: [Book], files: BookFileStore) -> StorageSummary {
        var summary = StorageSummary()
        for book in books {
            guard let path = book.localFilePath else { continue }
            let bytes = BookFileStore.size(of: files.url(forBookPath: path)) ?? 0
            if book.sourceKind == .local {
                summary.importedBooks += 1
                summary.importedBytes += bytes
            } else {
                summary.downloadedBooks += 1
                summary.downloadsBytes += bytes
                if book.isDetached { summary.detachedBooks += 1 }
            }
        }
        return summary
    }

    /// Removes every remote book's downloaded file, after stopping running downloads. Books stay and can be
    /// downloaded again, except detached ones, which are removed from the library (the UI says how many first).
    /// Imported books aren't touched. Carries on past a failure and throws the first one at the end.
    @discardableResult
    public func removeAllDownloads() async throws -> RemoveAllDownloadsOutcome {
        await downloads.cancelAllAndWait()
        var outcome = RemoveAllDownloadsOutcome()
        var firstError: (any Error)?
        for book in try await books.fetchLibrary(LibraryQuery()) {
            guard book.sourceKind != .local, book.localFilePath != nil else { continue }
            do {
                switch try await downloads.removeDownload(book.id) {
                case .removed: outcome.removed += 1
                case .removedFromLibrary: outcome.removedFromLibrary += 1
                case .nothingToRemove: break
                }
            } catch {
                firstError = firstError ?? error
            }
        }
        if let firstError { throw firstError }
        return outcome
    }
}

/// *Delete All App Data* (P4.4, App Store guideline 5.1.1(v)): returns the app to a fresh install's state.
/// Stops downloads, deletes every database row (books, bookmarks, collections, series, comics, and linked
/// sources), deletes the sources' tokens from the Keychain, and deletes every book, comic, and cover file. Files in the
/// linked services aren't touched. The app clears its own settings (UserDefaults) afterwards.
public struct AppDataEraser: Sendable {
    let database: AppDatabase
    let files: BookFileStore
    let downloads: DownloadManager
    /// Stopped first, so a sync can't save books, series, or covers after the erase (audit F2-C1).
    let syncEngine: SyncEngine?
    /// The comics' downloads and sync, stopped first for the same reason.
    let comicDownloads: ComicDownloadManager?
    let comicSyncEngine: ComicSyncEngine?
    /// Deletes every token whose source is gone, which after the erase is all of them. Nil in UI tests.
    let tokenCleanup: OrphanedTokenCleanup?

    public init(
        database: AppDatabase,
        files: BookFileStore,
        downloads: DownloadManager,
        syncEngine: SyncEngine?,
        comicDownloads: ComicDownloadManager? = nil,
        comicSyncEngine: ComicSyncEngine? = nil,
        tokenCleanup: OrphanedTokenCleanup?
    ) {
        self.database = database
        self.files = files
        self.downloads = downloads
        self.syncEngine = syncEngine
        self.comicDownloads = comicDownloads
        self.comicSyncEngine = comicSyncEngine
        self.tokenCleanup = tokenCleanup
    }

    public func eraseAll() async throws {
        await syncEngine?.cancelAndWait()
        await comicSyncEngine?.cancelAndWait()
        await downloads.cancelAllAndWait()
        await comicDownloads?.cancelAllAndWait()
        // The database first: if a later step fails, nothing points at missing files, and the launch-time token
        // cleanup removes any token left behind.
        try await database.eraseAllData()
        _ = try await tokenCleanup?.run()
        try files.removeAllFiles()
    }
}
