import BookStorage
import Foundation
import Persistence
import RemoteSources

/// Unlinks a comics folder, by the books' rules (`SourceUnlinker`): files in the service are never touched, chapters
/// that aren't downloaded are removed, and downloaded ones stay, in device backups again because each file is now the
/// only copy. Books, and a books folder in the same service, aren't affected. See docs/COMICS.md#unlinking.
public struct ComicUnlinker: Sendable {
    let comics: any ComicRepository
    let files: BookFileStore
    let downloads: ComicDownloadManager

    public init(comics: any ComicRepository, files: BookFileStore, downloads: ComicDownloadManager) {
        self.comics = comics
        self.files = files
        self.downloads = downloads
    }

    /// The chapters that will be removed and kept, for the confirmation.
    public func preview(sourceId: LibrarySource.ID) async throws -> UnlinkPreview {
        let chapters = try await comics.chapters(inSource: sourceId).filter(\.isListed)
        let downloaded = chapters.filter(\.isDownloaded).count
        return UnlinkPreview(notDownloaded: chapters.count - downloaded, downloaded: downloaded)
    }

    /// Stops the source's downloads, signs out of `remote` (this link's own sign-in, not the books'), then removes or
    /// detaches its comics.
    @discardableResult
    @concurrent
    public func unlink(sourceId: LibrarySource.ID, remote: (any RemoteSource)?) async throws -> ComicUnlinkChanges {
        let affected = try await comics.chapters(inSource: sourceId)
        await downloads.cancelAndWait(affected.map(\.id))
        // A failure leaves tokens that `OrphanedTokenCleanup` deletes at the next launch.
        try? await remote?.unlink()

        let changes = try await comics.unlinkSource(id: sourceId)
        for comic in changes.removedComics {
            if let cover = comic.coverPath { try? files.removeCover(atPath: cover) }
        }
        for chapter in changes.detached {
            if let path = chapter.localFilePath { try? files.setExcludedFromBackup(false, bookPath: path) }
        }
        return changes
    }
}

/// At launch: removes detached chapters whose file is gone, since they can't be downloaded again, and puts the files
/// of the others back into backups in case unlinking couldn't. The comics' `DetachedBookCheck`.
public struct DetachedChapterCheck: Sendable {
    let comics: any ComicRepository
    let files: BookFileStore

    public init(comics: any ComicRepository, files: BookFileStore) {
        self.comics = comics
        self.files = files
    }

    @concurrent
    public func run() async throws {
        for download in try await comics.downloads() where download.isDetached {
            guard let path = download.chapter.localFilePath else { continue }
            let file = files.url(forBookPath: path)
            if FileManager.default.isReadableFile(atPath: file.path(percentEncoded: false)) {
                try? files.setExcludedFromBackup(false, bookPath: path)
            } else if let cover = try await comics.removeDownload(download.chapter.id)?.coverPath {
                try? files.removeCover(atPath: cover)
            }
        }
    }
}

/// What downloaded comics take up, for Settings › Storage.
public struct ComicStorageSummary: Equatable, Sendable {
    public var chapters = 0
    public var bytes: Int64 = 0
    /// Of the chapters, those whose folder was unlinked: removing their download removes them for good.
    public var detachedChapters = 0

    public init() {}

    /// Reads file sizes, so call it off the main actor.
    public init(_ downloads: [DownloadedChapter], files: BookFileStore) {
        for download in downloads {
            guard let path = download.chapter.localFilePath else { continue }
            chapters += 1
            bytes += BookFileStore.size(of: files.url(forBookPath: path)) ?? 0
            if download.isDetached { detachedChapters += 1 }
        }
    }
}

/// Saves where the reader is in a chapter: lets `ReadingPositionSaver`, made for books, save chapters.
public struct ChapterPositions: ReadingPositionRepository {
    let comics: any ComicRepository

    public init(comics: any ComicRepository) {
        self.comics = comics
    }

    public func position(forBook chapterId: ComicChapter.ID) async throws -> ReadingPosition? {
        try await comics.chapter(id: chapterId)?.locatorJSON.map {
            ReadingPosition(bookId: chapterId, locatorJSON: $0)
        }
    }

    public func savePosition(_ position: ReadingPosition, progression: Double) async throws {
        try await comics.savePosition(position.bookId, locatorJSON: position.locatorJSON, progression: progression)
    }
}
