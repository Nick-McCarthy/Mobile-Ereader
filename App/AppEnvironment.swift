import BookStorage
import Core
import Foundation
import LibraryServices
import Persistence
import RemoteSources
import SwiftUI

/// Everything the features need, built once at launch. See docs/ARCHITECTURE.md#runtime-architecture.
struct AppEnvironment: Sendable {
    let repositories: DatabaseRepositories
    let files: BookFileStore
    let importer: LocalBookImporter
    /// Removes Keychain tokens left by an earlier install. Nil in UI tests, which never touch the Keychain.
    let tokenCleanup: OrphanedTokenCleanup?
    /// UI tests only (`-UITestSeedBooks`): books in each download state, and two collections, so audits see a
    /// non-empty library. With `-UITestManyBooks`, 5 000 books instead, for the performance tests (P6.2).
    let uiTestSeedBooks: [Book]
    /// Removes detached books whose file is gone (docs/REMOTE_SOURCES.md#unlinking--detached-books).
    let detachedBookCheck: DetachedBookCheck
    let bookSources: BookSources
    let syncEngine: SyncEngine
    let downloads: DownloadManager
    let unlinker: SourceUnlinker
    /// Tapping a book: open it, or download it first (P3.5).
    let opener: BookOpener
    /// The long-press menu's edits and removal (P3.6).
    let editor: BookEditor
    /// Settings › Storage: sizes and *Remove All Downloads* (P4.4).
    let storage: LibraryStorage
    /// Everything for the Comics tab, apart from the books' (P7, docs/COMICS.md).
    let comics: ComicServices
    /// *Delete All App Data* (P4.4).
    let eraser: AppDataEraser
    /// UI tests only (`-UITestLinkedFolder`): an empty folder to link as the iCloud source at launch.
    let uiTestLinkedFolder: URL?
    /// UI tests only (`-UITestLinkedComics`): a folder of generated comics to link and sync at launch.
    let uiTestComicsFolder: URL?
    /// UI tests only (`-UITestImportFolder <path>`): EPUBs to import at launch, for the App Store screenshots.
    let uiTestImportFolder: URL?
    /// UI tests only: the downloaded seed book's file. A small EPUB; text with `-UITestCorruptBook`; a book that
    /// tries to reach the network with `-UITestRemoteLoadingBook`; one marked as DRM-protected with
    /// `-UITestDRMBook`; a reader QA book with `-UITestQABook <name>` (`UITestQABook`, P5.8); and none at all with
    /// `-UITestMissingBookFile` (the library then says it's missing).
    let uiTestBookFile: Data?

    init(
        database: AppDatabase,
        files: BookFileStore,
        usesKeychain: Bool = true,
        uiTestSeedBooks: [Book] = [],
        uiTestLinkedFolder: URL? = nil,
        uiTestComicsFolder: URL? = nil,
        uiTestImportFolder: URL? = nil,
        uiTestBookFile: Data? = nil,
        oauthApps: OAuthApps = .none,
        authenticator: (any WebAuthenticator)? = nil,
        uiTestTokenStores: [SourceKind: any TokenStore] = [:],
        http: any HTTPClient = URLSession.ephemeralClient
    ) {
        self.repositories = DatabaseRepositories(database: database)
        self.files = files
        self.importer = LocalBookImporter(books: repositories.books, series: repositories.series, files: files)
        let sources = repositories.sources
        let comicSources = repositories.comicSources
        let stores = usesKeychain ? OrphanedTokenCleanup.keychainStores() : nil
        self.tokenCleanup = stores.map { OrphanedTokenCleanup(sources: [sources, comicSources], stores: $0) }
        self.uiTestSeedBooks = uiTestSeedBooks
        self.detachedBookCheck = DetachedBookCheck(books: repositories.books, files: files)
        let bookSources = BookSources(
            sources: sources,
            apps: oauthApps,
            tokenStores: stores ?? uiTestTokenStores,
            http: http,
            authenticator: authenticator
        )
        self.bookSources = bookSources
        self.syncEngine = SyncEngine(
            books: repositories.books,
            series: repositories.series,
            sources: sources,
            files: files
        )
        let downloads = DownloadManager(books: repositories.books, files: files)
        self.downloads = downloads
        self.unlinker = SourceUnlinker(books: repositories.books, sources: sources, files: files, downloads: downloads)
        self.opener = BookOpener(
            books: repositories.books,
            sources: sources,
            files: files,
            downloads: downloads,
            remote: { bookSources.remote(for: $0) }
        )
        self.editor = BookEditor(books: repositories.books, files: files)
        self.storage = LibraryStorage(books: repositories.books, files: files, downloads: downloads)
        self.comics = ComicServices(
            repositories: repositories,
            files: files,
            bookSources: BookSources(
                sources: comicSources,
                content: .comics,
                apps: oauthApps,
                tokenStores: stores ?? uiTestTokenStores,
                http: http,
                authenticator: authenticator
            )
        )
        self.eraser = AppDataEraser(
            database: database,
            files: files,
            downloads: downloads,
            syncEngine: syncEngine,
            comicDownloads: comics.downloads,
            comicSyncEngine: comics.syncEngine,
            tokenCleanup: tokenCleanup
        )
        self.uiTestLinkedFolder = uiTestLinkedFolder
        self.uiTestComicsFolder = uiTestComicsFolder
        self.uiTestImportFolder = uiTestImportFolder
        self.uiTestBookFile = uiTestBookFile
    }

    /// One-off work at launch: removes Keychain tokens left by an earlier install (finding F-A1), removes
    /// detached books whose file is gone, and seeds the UI-test books (after that check, which would remove them).
    func prepareAtLaunch() async {
        if let uiTestLinkedFolder { _ = try? await bookSources.linkFolder(at: uiTestLinkedFolder) }
        _ = try? await tokenCleanup?.run()
        _ = try? await detachedBookCheck.run()
        try? await comics.detachedCheck.run()
        if let uiTestComicsFolder, let source = try? await comics.bookSources.linkFolder(at: uiTestComicsFolder) {
            _ = try? await comics.syncEngine.sync(comics.bookSources.syncTargets(for: [source]))
        }
        for book in uiTestSeedBooks {
            // A small real EPUB, so the downloaded book opens in the reader (or a test's variant of it). Written
            // whole before the book is listed, so a test can't open it half written (P5.8's books are megabytes).
            if let path = book.localFilePath, let uiTestBookFile {
                let url = files.url(forBookPath: path)
                try? FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try? uiTestBookFile.write(to: url, options: .atomic)
            }
        }
        // In one transaction, so the library shows them all at once.
        try? await repositories.books.save(uiTestSeedBooks)
        if uiTestSeedBooks.contains(where: { $0.id == "uitest-book" }) {
            await seedUITestCollections()
            await seedUITestSeries()
        }
        if let uiTestImportFolder { await importUITestFolder(uiTestImportFolder) }
    }

    /// Imports the folder's EPUBs, in name order, as the user's *Import a File* would. Each subfolder's books also
    /// go into a collection named after it. The App Store screenshots use it (P6.5, docs/CI_AND_BUILD.md).
    private func importUITestFolder(_ folder: URL) async {
        let manager = FileManager.default
        let items = (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        for item in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            if item.pathExtension.lowercased() == "epub" {
                _ = try? await importer.importBook(from: item, duplicates: .keepBoth)
            } else if (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
                let collection = try? await repositories.collections.createCollection(named: item.lastPathComponent)
            {
                let books = (try? manager.contentsOfDirectory(at: item, includingPropertiesForKeys: nil)) ?? []
                for book in books.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
                where book.pathExtension.lowercased() == "epub" {
                    guard let imported = try? await importer.importBook(from: book, duplicates: .keepBoth) else {
                        continue
                    }
                    try? await repositories.collections.addBook(imported.id, toCollection: collection.id)
                }
            }
        }
    }

    /// "Earthsea" holds Tombs as #2, and "Empty Series" nothing.
    private func seedUITestSeries() async {
        let series = repositories.series
        guard let earthsea = try? await series.createSeries(named: "Earthsea") else { return }
        try? await series.setSeries(earthsea.id, position: 2, forBook: "uitest-book")
        _ = try? await series.createSeries(named: "Empty Series")
    }

    /// "Le Guin" holds both Le Guin books and "Favourites" one of them; the other two books are in none.
    private func seedUITestCollections() async {
        let collections = repositories.collections
        guard let leGuin = try? await collections.createCollection(named: "Le Guin"),
            let favourites = try? await collections.createCollection(named: "Favourites")
        else { return }
        try? await collections.addBook("uitest-book", toCollection: leGuin.id)
        try? await collections.addBook("uitest-failed", toCollection: leGuin.id)
        try? await collections.addBook("uitest-book", toCollection: favourites.id)
    }

    #if DEBUG
        /// A downloaded book part-read (with a small EPUB file), a placeholder book not downloaded, one whose download
        /// failed, and one missing from its folder. Remote books have no source, so they count as detached; that
        /// doesn't change how they show, and tapping one says its file is missing.
        private static var uiTestBooks: [Book] {
            var tombs = Book(
                id: "uitest-book",
                sourceKind: .local,
                title: "The Tombs of Atuan",
                authorRaw: "Ursula K. Le Guin"
            )
            tombs.downloadState = .downloaded
            tombs.localFilePath = "Books/local/uitest-book.epub"
            tombs.progression = 0.42
            tombs.publicationDate = "1971"
            tombs.publicationDateSort = 1971_0000
            var placeholder = Book(id: "uitest-placeholder", sourceKind: .iCloud, title: nil, authorRaw: nil)
            placeholder.downloadState = .notDownloaded
            var failed = Book(
                id: "uitest-failed",
                sourceKind: .iCloud,
                title: "The Left Hand of Darkness",
                authorRaw: "Le Guin, Ursula K."
            )
            failed.downloadState = .failed
            var missing = Book(
                id: "uitest-missing",
                sourceKind: .iCloud,
                title: "Anathem",
                authorRaw: "Neal Stephenson"
            )
            missing.downloadState = .notDownloaded
            missing.isMissingFromSource = true
            return [tombs, placeholder, failed, missing]
        }

        /// 5 000 books for the performance tests (P6.2): no covers, so every cell draws a placeholder (the slower
        /// path), with varied titles, authors, years, and download states.
        private static var uiTestManyBooks: [Book] {
            (1...5_000).map { n in
                var book = Book(
                    id: "uitest-many-\(n)",
                    sourceKind: .iCloud,
                    title: "Book \(n)",
                    authorRaw: "Author \(n % 400)"
                )
                book.publicationDateSort = 19_000_000 + n * 100
                book.downloadState = n.isMultiple(of: 3) ? .downloaded : .notDownloaded
                book.progression = n.isMultiple(of: 7) ? 0.5 : 0
                return book
            }
        }

        private static func seedBookFile(for arguments: [String]) -> Data? {
            if arguments.contains("-UITestMissingBookFile") { return nil }
            if arguments.contains("-UITestCorruptBook") { return Data("UI test".utf8) }
            if arguments.contains("-UITestDRMBook") { return UITestBook.drmEPUB }
            if arguments.contains("-UITestRemoteLoadingBook") { return UITestBook.remoteLoadingEPUB }
            if let book = UITestQABook(arguments: arguments) { return book.epub }
            return UITestBook.epub
        }
    #endif

    /// The on-device database and folders. UI tests (`-UITestMode`) get an empty in-memory library instead,
    /// so runs don't depend on each other.
    /// UI-test mode exists only in Debug builds (the UI tests build Debug), so a release build ships neither it nor
    /// the test books (A2.6, F2-G1).
    @MainActor
    static func live(arguments: [String] = ProcessInfo.processInfo.arguments) throws -> AppEnvironment {
        #if DEBUG
            if arguments.contains("-UITestMode") {
                let root = FileManager.default.temporaryDirectory
                    .appendingPathComponent("UITest-\(UUID().uuidString)", isDirectory: true)
                let files = BookFileStore(
                    applicationSupport: root.appendingPathComponent("Support", isDirectory: true),
                    caches: root.appendingPathComponent("Caches", isDirectory: true)
                )
                var seed = arguments.contains("-UITestSeedBooks") ? uiTestBooks : []
                if arguments.contains("-UITestManyBooks") { seed = uiTestManyBooks }
                // Each run starts in the default view mode and sort, whatever an earlier test chose.
                let keys = [
                    LibraryViewMode.storageKey,
                    LibraryViewMode.comicsStorageKey,
                    ComicSortMenu.sortKey,
                    ComicSortMenu.reversedKey,
                    LibrarySortMenu.sortKey,
                    LibrarySortMenu.reversedKey,
                    StoredIDSet.libraryCollapsedKey,
                    StoredIDSet.collectionsCollapsedKey,
                    StoredIDSet.seriesCollapsedKey,
                    CollectionsTabMode.storageKey,
                    AuthorDisplayFormat.storageKey,
                    ReaderPreferenceStore.storageKey,
                    CustomPageColours.storageKey,
                    OrientationLock.storageKey,
                    AppAppearance.storageKey,
                    AppAppearance.customBackgroundKey,
                    AppAppearance.customTextKey,
                ]
                for key in keys {
                    UserDefaults.standard.removeObject(forKey: key)
                }
                var folder: URL?
                if arguments.contains("-UITestLinkedFolder") {
                    let books = root.appendingPathComponent("UITest Books", isDirectory: true)
                    try FileManager.default.createDirectory(at: books, withIntermediateDirectories: true)
                    folder = books
                }
                var comicsFolder: URL?
                if arguments.contains("-UITestLinkedComics") {
                    let comics = root.appendingPathComponent("UITest Comics", isDirectory: true)
                    try UITestComics.write(to: comics)
                    comicsFolder = comics
                }
                var importFolder: URL?
                if let flag = arguments.firstIndex(of: "-UITestImportFolder"), flag + 1 < arguments.count {
                    importFolder = URL(fileURLWithPath: arguments[flag + 1], isDirectory: true)
                }
                // A made-up OneDrive to sign in to and link (`-UITestOneDrive`).
                let oneDrive = arguments.contains("-UITestOneDrive")
                return AppEnvironment(
                    database: try AppDatabase.inMemory(),
                    files: files,
                    usesKeychain: false,
                    uiTestSeedBooks: seed,
                    uiTestLinkedFolder: folder,
                    uiTestComicsFolder: comicsFolder,
                    uiTestImportFolder: importFolder,
                    uiTestBookFile: seedBookFile(for: arguments),
                    oauthApps: oneDrive ? UITestOneDrive.apps : .none,
                    authenticator: oneDrive ? UITestAuthenticator() : nil,
                    uiTestTokenStores: oneDrive ? [.oneDrive: UITestTokenStore()] : [:],
                    http: oneDrive ? UITestDriveHTTP() : URLSession.ephemeralClient
                )
            }
        #endif
        return AppEnvironment(
            database: try AppDatabase.onDisk(at: AppDatabase.defaultURL()),
            files: try .standard(),
            oauthApps: .bundled(),
            authenticator: SystemWebAuthenticator()
        )
    }
}

extension OAuthApps {
    /// The Dropbox and Microsoft registrations built into this copy of the app: Info.plist values filled from
    /// `Config/Secrets.xcconfig` (repository variables in CI). Empty in a build without them, so those services
    /// show as not available. See docs/REMOTE_SOURCES.md.
    static func bundled(_ bundle: Bundle = .main) -> OAuthApps {
        OAuthApps(
            dropboxAppKey: bundle.object(forInfoDictionaryKey: "DropboxAppKey") as? String,
            microsoftClientId: bundle.object(forInfoDictionaryKey: "MicrosoftClientID") as? String,
            bundleIdentifier: bundle.bundleIdentifier ?? ""
        )
    }
}

extension EnvironmentValues {
    @Entry var appEnvironment: AppEnvironment? = nil
}
