import BookStorage
import Core
import Foundation
import LibraryServices
import Persistence
import RemoteSources
import RemoteSourcesTesting
import Testing

@Suite("Library storage and erasing app data")
struct LibraryStorageTests {
    let root: URL
    let files: BookFileStore
    let database: AppDatabase
    let repositories: DatabaseRepositories
    let downloads: DownloadManager
    let source = LibrarySource(id: "src", kind: .dropbox)

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        files = BookFileStore(
            applicationSupport: root.appendingPathComponent("Support", isDirectory: true),
            caches: root.appendingPathComponent("Caches", isDirectory: true)
        )
        database = try AppDatabase.inMemory()
        repositories = DatabaseRepositories(database: database)
        downloads = DownloadManager(books: repositories.books, files: files)
    }

    private func cleanUp() {
        try? FileManager.default.removeItem(at: root)
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    /// Writes `size` bytes as the book's file and saves the book pointing at it.
    private func saveBook(_ book: Book, path: String?, size: Int) async throws {
        var book = book
        if let path {
            let url = files.url(forBookPath: path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try Data(repeating: 1, count: size).write(to: url)
            book.localFilePath = path
            book.downloadState = .downloaded
        } else {
            book.downloadState = .notDownloaded
        }
        try await repositories.books.save(book)
    }

    /// An imported book (10 bytes), a downloaded synced book (20), a downloaded detached book (5), and a synced
    /// book that isn't downloaded.
    private func seed() async throws {
        try await repositories.sources.addSource(source)
        try await saveBook(
            Book(id: "imported", sourceKind: .local, title: "Imported", authorRaw: "A"),
            path: "Books/local/imported.epub",
            size: 10
        )
        var synced = Book(id: "synced", sourceKind: .dropbox, title: "Synced", authorRaw: "B")
        synced.sourceId = source.id
        synced.remoteId = "id:synced"
        try await saveBook(synced, path: "Books/remote/synced.epub", size: 20)
        let detached = Book(id: "detached", sourceKind: .oneDrive, title: "Detached", authorRaw: "C")
        try await saveBook(detached, path: "Books/remote/detached.epub", size: 5)
        var remoteOnly = Book(id: "remote-only", sourceKind: .dropbox, title: "Remote", authorRaw: "D")
        remoteOnly.sourceId = source.id
        remoteOnly.remoteId = "id:remote-only"
        try await saveBook(remoteOnly, path: nil, size: 0)
    }

    @Test("The summary counts downloads (and detached ones) apart from imported books")
    func summary() async throws {
        defer { cleanUp() }
        try await seed()
        let books = try await repositories.books.fetchLibrary(LibraryQuery())

        let summary = LibraryStorage.summary(of: books, files: files)

        #expect(
            summary
                == StorageSummary(
                    downloadedBooks: 2,
                    downloadsBytes: 25,
                    detachedBooks: 1,
                    importedBooks: 1,
                    importedBytes: 10
                )
        )
    }

    @Test("Remove All Downloads deletes remote files, removes detached books, and keeps imported ones")
    func removeAllDownloads() async throws {
        defer { cleanUp() }
        try await seed()
        let storage = LibraryStorage(books: repositories.books, files: files, downloads: downloads)

        let outcome = try await storage.removeAllDownloads()

        #expect(outcome == RemoveAllDownloadsOutcome(removed: 1, removedFromLibrary: 1))
        let synced = try #require(try await repositories.books.book(id: "synced"))
        #expect(synced.downloadState == .notDownloaded)
        #expect(synced.localFilePath == nil)
        #expect(!exists(files.url(forBookPath: "Books/remote/synced.epub")))
        #expect(try await repositories.books.book(id: "detached") == nil)
        #expect(!exists(files.url(forBookPath: "Books/remote/detached.epub")))
        let imported = try #require(try await repositories.books.book(id: "imported"))
        #expect(imported.localFilePath == "Books/local/imported.epub")
        #expect(exists(files.url(forBookPath: "Books/local/imported.epub")))
        let after = LibraryStorage.summary(of: try await repositories.books.fetchLibrary(LibraryQuery()), files: files)
        #expect(after.downloadedBooks == 0)
        #expect(after.importedBooks == 1)
    }

    @Test("Delete All App Data empties the database, deletes files, covers, and tokens, and leaves the app usable")
    func eraseAll() async throws {
        defer { cleanUp() }
        try await seed()
        let collection = try await repositories.collections.createCollection(named: "Favourites")
        try await repositories.collections.addBook("imported", toCollection: collection.id)
        let series = try await repositories.series.createSeries(named: "Earthsea")
        try await repositories.series.setSeries(series.id, position: 1, forBook: "synced")
        _ = try files.saveCover(Data([1, 2, 3]), bookId: "imported")
        let tokens = InMemoryTokenStore()
        try tokens.save(OAuthTokens(accessToken: "a", refreshToken: "r", expiresAt: nil), forSource: source.id)
        let cleanup = OrphanedTokenCleanup(sources: [repositories.sources], stores: [.dropbox: tokens])
        let eraser = AppDataEraser(
            database: database,
            files: files,
            downloads: downloads,
            syncEngine: nil,
            tokenCleanup: cleanup
        )

        try await eraser.eraseAll()

        #expect(try await repositories.books.fetchLibrary(LibraryQuery()).isEmpty)
        #expect(try await repositories.books.fetchLibrary(LibraryQuery(searchText: "Imported")).isEmpty)
        #expect(try await repositories.collections.collections(containing: "imported").isEmpty)
        #expect(try await repositories.sources.source(kind: .dropbox) == nil)
        #expect(try await repositories.series.series(containing: "synced") == nil)
        #expect(try tokens.storedSourceIds().isEmpty)
        #expect(!exists(files.applicationSupport.appendingPathComponent("Books", isDirectory: true)))
        #expect(!exists(files.coversDirectory))

        // The schema is intact: the app carries on with an empty library.
        _ = try await repositories.collections.createCollection(named: "Favourites")
        try await repositories.books.save(Book(id: "new", sourceKind: .local, title: "New", authorRaw: "E"))
        #expect(try await repositories.books.fetchLibrary(LibraryQuery()).map(\.id) == ["new"])
    }

    @Test("Delete All App Data stops a running sync first, so nothing it read comes back", .timeLimit(.minutes(1)))
    func eraseDuringSync() async throws {
        defer { cleanUp() }
        // Without ranged reads, the metadata read downloads the file, which the fake holds mid-way.
        let remote = FakeRemoteSource(kind: .iCloud, supportsRangedReads: false)
        let linked = LibrarySource(kind: .iCloud, rootId: "", rootDisplayPath: "/")
        try await repositories.sources.addSource(linked)
        let book = try await EPUBBytes.make(title: "A Wizard of Earthsea", series: ("Earthsea", 1))
        _ = await remote.putFile("/Earthsea.epub", data: book)
        await remote.holdDownloads()
        let engine = SyncEngine(
            books: repositories.books,
            series: repositories.series,
            sources: repositories.sources,
            files: files
        )
        let sync = Task { try await engine.sync([SyncTarget(source: linked, remote: remote)]) }
        var waited = 0
        while await remote.heldDownloads == 0, waited < 5_000 {
            waited += 1
            try await Task.sleep(for: .milliseconds(1))
        }
        try #require(await remote.heldDownloads == 1, "the metadata read never started")
        let eraser = AppDataEraser(
            database: database,
            files: files,
            downloads: downloads,
            syncEngine: engine,
            tokenCleanup: nil
        )

        try await eraser.eraseAll()

        #expect(await engine.isSyncing == false)
        await remote.releaseDownloads()
        #expect(try await sync.value[linked.id] == .cancelled)
        #expect(try await repositories.books.fetchLibrary(LibraryQuery()).isEmpty)
        #expect(try await firstValue(of: repositories.series.observeSeries()).isEmpty)
        #expect(try await repositories.sources.source(id: linked.id) == nil)
        #expect(!exists(files.coversDirectory))
    }

    private func firstValue<T: Sendable>(of stream: AsyncThrowingStream<T, any Error>) async throws -> T {
        for try await value in stream { return value }
        throw CancellationError()
    }
}
