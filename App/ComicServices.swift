import BookStorage
import Core
import LibraryServices
import Persistence
import RemoteSources
import SwiftUI

/// What the Comics tab needs, apart from the books' services, so linking, syncing, or unlinking one never affects
/// the other. See docs/COMICS.md.
struct ComicServices: Sendable {
    /// The folders linked for comics.
    let bookSources: BookSources
    let syncEngine: ComicSyncEngine
    let downloads: ComicDownloadManager
    let unlinker: ComicUnlinker
    let detachedCheck: DetachedChapterCheck

    init(repositories: DatabaseRepositories, files: BookFileStore, bookSources: BookSources) {
        self.bookSources = bookSources
        syncEngine = ComicSyncEngine(
            comics: repositories.comics,
            sources: repositories.comicSources,
            files: files
        )
        let downloads = ComicDownloadManager(
            comics: repositories.comics,
            sources: repositories.comicSources,
            files: files,
            remote: { bookSources.remote(for: $0) }
        )
        self.downloads = downloads
        unlinker = ComicUnlinker(comics: repositories.comics, files: files, downloads: downloads)
        detachedCheck = DetachedChapterCheck(comics: repositories.comics, files: files)
    }
}

/// The linked folders of books or of comics, for the screens that serve both: the source rows, a source's own screen,
/// and the sync banner.
struct SourceServices: Sendable {
    let repository: any LibrarySourceRepository
    let linking: BookSources
    let preview: @Sendable (LibrarySource.ID) async throws -> UnlinkPreview
    let unlink: @Sendable (LibrarySource.ID, (any RemoteSource)?) async throws -> Void
}

extension AppEnvironment {
    func sources(for content: LibraryContent) -> SourceServices {
        switch content {
        case .books:
            let unlinker = unlinker
            return SourceServices(
                repository: repositories.sources,
                linking: bookSources,
                preview: { try await unlinker.preview(sourceId: $0) },
                unlink: { _ = try await unlinker.unlink(sourceId: $0, remote: $1) }
            )
        case .comics:
            let unlinker = comics.unlinker
            return SourceServices(
                repository: repositories.comicSources,
                linking: comics.bookSources,
                preview: { try await unlinker.preview(sourceId: $0) },
                unlink: { _ = try await unlinker.unlink(sourceId: $0, remote: $1) }
            )
        }
    }
}

extension EnvironmentValues {
    /// Whether the source screens and the sync banner are about books or comics.
    @Entry var libraryContent = LibraryContent.books
    /// Runs the comics' syncs. The books' coordinator is in the environment by type.
    @Entry var comicsSync: SyncCoordinator? = nil
}

extension View {
    /// Makes the source screens and the sync banner inside work with the comics' folders and their sync.
    func forComics(sync: SyncCoordinator?) -> some View {
        environment(\.libraryContent, .comics).environment(sync)
    }
}
