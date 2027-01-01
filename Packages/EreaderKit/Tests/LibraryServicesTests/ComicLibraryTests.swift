import BookStorage
import Core
import CoreGraphics
import Foundation
import ImageIO
import LibraryServices
import Persistence
import ReadiumZIPFoundation
import RemoteSources
import RemoteSourcesTesting
import Testing

/// Comics from folder to device: sync, covers, downloads, and unlinking, with a fake service.
@Suite("Comics")
struct ComicLibraryTests {
    let root: URL
    let files: BookFileStore
    let repositories: DatabaseRepositories

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        files = BookFileStore(
            applicationSupport: root.appendingPathComponent("Support", isDirectory: true),
            caches: root.appendingPathComponent("Caches", isDirectory: true)
        )
        repositories = DatabaseRepositories(database: try AppDatabase.inMemory())
    }

    private func cleanUp() {
        try? FileManager.default.removeItem(at: root)
    }

    private var comics: any ComicRepository { repositories.comics }

    private func link(
        _ remote: FakeRemoteSource,
        rootPath: String = ""
    ) async throws -> LibrarySource {
        let source = LibrarySource(
            kind: remote.kind, rootId: rootPath, rootDisplayPath: rootPath.isEmpty ? "/" : rootPath)
        try await repositories.comicSources.addSource(source)
        return source
    }

    @discardableResult
    private func sync(_ source: LibrarySource, _ remote: FakeRemoteSource) async throws -> SyncOutcome? {
        let engine = ComicSyncEngine(comics: comics, sources: repositories.comicSources, files: files)
        return try await engine.sync([SyncTarget(source: source, remote: remote)])[source.id]
    }

    private func downloads(_ remote: FakeRemoteSource) -> ComicDownloadManager {
        ComicDownloadManager(
            comics: comics, sources: repositories.comicSources, files: files, remote: { _ in remote })
    }

    private func listed() async throws -> [ComicSummary] {
        for try await latest in comics.observeComics() { return latest.arranged(by: .title) }
        return []
    }

    private func chapters(of comic: ComicSummary) async throws -> [ComicChapter] {
        for try await latest in comics.observeComic(id: comic.id) { return latest?.chapters ?? [] }
        return []
    }

    private func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: files.url(forBookPath: path).path(percentEncoded: false))
    }

    // MARK: Sync

    @Test("A folder is a comic and each CBZ in it a chapter, in natural order, with the first page as the cover")
    func syncGroupsChapters() async throws {
        defer { cleanUp() }
        let remote = FakeRemoteSource(content: .comics)
        let chapter = try await ComicBytes.make()
        for path in ["/Comics/Moth/Chapter 10.cbz", "/Comics/Moth/Chapter 2.cbz", "/Comics/One Shot.cbz"] {
            await remote.putFile(path, data: chapter)
        }
        await remote.putFile("/Comics/Moth/book.epub")
        await remote.putFile("/Books/Other/Chapter 1.cbz", data: chapter)
        let source = try await link(remote, rootPath: "/Comics")

        #expect(try await sync(source, remote) == .synced)

        let comics = try await listed()
        #expect(comics.map(\.comic.title) == ["Moth", "One Shot"])
        #expect(comics.map(\.chapterCount) == [2, 1])
        #expect(try await chapters(of: comics[0]).map(\.title) == ["Chapter 2", "Chapter 10"])
        let cover = try #require(comics[0].comic.coverPath)
        #expect(BookFileStore.size(of: files.url(forCoverPath: cover)) ?? 0 > 0)
        #expect(await remote.downloadCount == 0, "covers are read without downloading the chapter")
        #expect(try await repositories.books.fetchLibrary(LibraryQuery()).isEmpty, "comics aren't books")
    }

    @Test("Changes are followed: new, changed, and missing chapters, keeping reading state")
    func incrementalSync() async throws {
        defer { cleanUp() }
        let remote = FakeRemoteSource(content: .comics)
        let data = try await ComicBytes.make()
        await remote.putFile("/Moth/1.cbz", data: data)
        await remote.putFile("/Moth/2.cbz", data: data)
        let source = try await link(remote)
        try await sync(source, remote)
        let moth = try #require(try await listed().first)
        let first = try #require(try await chapters(of: moth).first)
        try await comics.savePosition(first.id, locatorJSON: "{}", progression: 0.4)
        try await comics.setRead(true, chapters: [first.id])

        await remote.putFile("/Moth/1.cbz", data: data)
        await remote.removeFile("/Moth/2.cbz")
        await remote.putFile("/Moth/3.cbz", data: data)
        #expect(try await sync(source, remote) == .synced)

        let updated = try #require(try await listed().first)
        #expect(updated.id == moth.id)
        #expect(updated.readCount == 1)
        let now = try await chapters(of: updated)
        #expect(now.map(\.title) == ["1", "3"])
        #expect(now[0].id == first.id)
        #expect(now[0].progression == 0.4)
        #expect(now[0].remoteVersion != first.remoteVersion)
        #expect(updated.comic.coverVersion == now[0].coverVersion, "the cover follows its chapter")
    }

    @Test("A chapter that isn't a CBZ leaves its comic listed without a cover, and isn't read again")
    func unreadableCover() async throws {
        defer { cleanUp() }
        let remote = FakeRemoteSource(content: .comics)
        await remote.putFile("/Broken/1.cbz", data: Data("not a zip".utf8))
        let source = try await link(remote)
        #expect(try await sync(source, remote) == .synced)
        let comic = try #require(try await listed().first)
        #expect(comic.comic.coverPath == nil)
        #expect(try await comics.comicsNeedingCover(inSource: source.id).isEmpty)
    }

    @Test("Lost access marks the comics source, not the books' one in the same service")
    func needsRelink() async throws {
        defer { cleanUp() }
        let books = LibrarySource(kind: .dropbox)
        try await repositories.sources.addSource(books)
        let remote = FakeRemoteSource(content: .comics)
        let source = try await link(remote)
        await remote.expireAuth()
        #expect(try await sync(source, remote) == .needsRelink)
        #expect(try await repositories.comicSources.source(id: source.id)?.status == .needsRelink)
        #expect(try await repositories.sources.source(id: books.id)?.status == .ok)
    }

    // MARK: Downloads

    @Test("Opening a chapter downloads it once; a changed one is fetched again, or read as it is offline")
    func download() async throws {
        defer { cleanUp() }
        let remote = FakeRemoteSource(content: .comics)
        let data = try await ComicBytes.make()
        await remote.putFile("/Moth/1.cbz", data: data)
        let source = try await link(remote)
        try await sync(source, remote)
        let moth = try #require(try await listed().first)
        let chapter = try #require(try await chapters(of: moth).first)
        let manager = downloads(remote)

        let ready = try await manager.readyToRead(chapter.id)
        let path = try #require(ready.localFilePath)
        #expect(path == "Comics/\(chapter.id).cbz")
        #expect(try Data(contentsOf: files.url(forBookPath: path)) == data)
        #expect(try await backupExclusion(of: files.url(forBookPath: path), settlingOn: true) == true)
        _ = try await manager.readyToRead(chapter.id)
        #expect(await remote.downloadCount == 1)

        await remote.putFile("/Moth/1.cbz", data: data)
        try await sync(source, remote)
        await remote.expireAuth()
        #expect(try await manager.readyToRead(chapter.id).isDownloadStale, "the old copy still opens")
        _ = try await remote.link()
        #expect(try await !manager.readyToRead(chapter.id).isDownloadStale)

        try await manager.removeDownload(chapter.id)
        #expect(!exists(path))
        #expect(try await listed().first?.downloadedCount == 0)
    }

    @Test("A chapter that can't be fetched says why")
    func downloadFailure() async throws {
        defer { cleanUp() }
        let remote = FakeRemoteSource(content: .comics)
        await remote.putFile("/Moth/1.cbz", data: try await ComicBytes.make())
        let source = try await link(remote)
        try await sync(source, remote)
        let moth = try #require(try await listed().first)
        let chapter = try #require(try await chapters(of: moth).first)
        await remote.expireAuth()
        let manager = downloads(remote)
        await #expect(throws: BookOpenError.needsRelink) { _ = try await manager.readyToRead(chapter.id) }
    }

    // MARK: Unlinking

    @Test("Unlinking comics keeps downloaded chapters, and every book and books folder; linking again re-attaches")
    func unlinkComics() async throws {
        defer { cleanUp() }
        let bookSource = LibrarySource(kind: .dropbox)
        try await repositories.sources.addSource(bookSource)
        var book = Book(sourceKind: .dropbox, title: "A Book", authorRaw: nil, dateAdded: Date())
        book.sourceId = bookSource.id
        book.remoteId = "/Books/a.epub"
        try await repositories.books.save(book)

        let remote = FakeRemoteSource(content: .comics)
        let data = try await ComicBytes.make()
        for path in ["/Moth/1.cbz", "/Moth/2.cbz", "/Other/1.cbz"] { await remote.putFile(path, data: data) }
        let source = try await link(remote)
        try await sync(source, remote)
        let moth = try #require(try await listed().first { $0.comic.title == "Moth" })
        let first = try #require(try await chapters(of: moth).first)
        let manager = downloads(remote)
        let path = try #require(try await manager.readyToRead(first.id).localFilePath)
        try await comics.setRead(true, chapters: [first.id])

        let unlinker = ComicUnlinker(comics: comics, files: files, downloads: manager)
        #expect(try await unlinker.preview(sourceId: source.id) == UnlinkPreview(notDownloaded: 2, downloaded: 1))
        try await unlinker.unlink(sourceId: source.id, remote: remote)

        let left = try await listed()
        #expect(left.map(\.comic.title) == ["Moth"])
        #expect(left[0].comic.isDetached)
        #expect(left[0].chapterCount == 1)
        #expect(exists(path))
        #expect(try await backupExclusion(of: files.url(forBookPath: path), settlingOn: false) != true)
        #expect(try await repositories.comicSources.source(kind: .dropbox) == nil)
        #expect(try await repositories.sources.source(kind: .dropbox)?.id == bookSource.id)
        #expect(try await repositories.books.book(id: book.id)?.sourceId == bookSource.id)

        let again = try await link(remote)
        try await sync(again, remote)
        let reattached = try #require(try await listed().first { $0.comic.title == "Moth" })
        #expect(reattached.id == moth.id)
        #expect(reattached.chapterCount == 2)
        #expect(reattached.readCount == 1)
        #expect(reattached.downloadedCount == 1)
    }

    @Test("Unlinking books leaves comics as they are")
    func unlinkBooks() async throws {
        defer { cleanUp() }
        let bookSource = LibrarySource(kind: .dropbox)
        try await repositories.sources.addSource(bookSource)
        let remote = FakeRemoteSource(content: .comics)
        await remote.putFile("/Moth/1.cbz", data: try await ComicBytes.make())
        let source = try await link(remote)
        try await sync(source, remote)

        let unlinker = SourceUnlinker(
            books: repositories.books, sources: repositories.sources, files: files, downloads: nil)
        try await unlinker.unlink(sourceId: bookSource.id, remote: nil)

        #expect(try await repositories.sources.source(kind: .dropbox) == nil)
        #expect(try await repositories.comicSources.source(id: source.id) != nil)
        #expect(try await listed().first?.comic.sourceId == source.id)
    }

    @Test("A detached chapter's download is its only copy: removing the last one removes the comic")
    func removeDetached() async throws {
        defer { cleanUp() }
        let remote = FakeRemoteSource(content: .comics)
        await remote.putFile("/Moth/1.cbz", data: try await ComicBytes.make())
        let source = try await link(remote)
        try await sync(source, remote)
        let moth = try #require(try await listed().first)
        let chapter = try #require(try await chapters(of: moth).first)
        let manager = downloads(remote)
        try await manager.download(chapter.id)
        try await ComicUnlinker(comics: comics, files: files, downloads: manager)
            .unlink(sourceId: source.id, remote: nil)

        try await DetachedChapterCheck(comics: comics, files: files).run()
        #expect(try await listed().count == 1, "its file is there, so it stays")
        try await manager.removeAllDownloads()
        #expect(try await listed().isEmpty)
    }

    // MARK: Order

    @Test("Comics sort by last opened, title, or date added, and search ignores case and accents")
    func arrange() {
        func summary(_ title: String, added: Double, opened: Double?) -> ComicSummary {
            var comic = Comic(
                id: title, sourceKind: .iCloud, sourceId: nil, folderKey: title, title: title,
                dateAdded: Date(timeIntervalSince1970: added))
            comic.lastOpenedAt = opened.map(Date.init(timeIntervalSince1970:))
            return ComicSummary(comic: comic, chapterCount: 1)
        }
        let all = [
            summary("The Étoile", added: 3, opened: nil), summary("Zed", added: 1, opened: 5),
            summary("Ant", added: 2, opened: 9), summary("Bee", added: 4, opened: nil),
        ]
        #expect(all.arranged(by: .recentlyViewed).map(\.id) == ["Ant", "Zed", "Bee", "The Étoile"])
        #expect(all.arranged(by: .recentlyViewed, reversed: true).map(\.id) == ["Zed", "Ant", "Bee", "The Étoile"])
        #expect(all.arranged(by: .title).map(\.id) == ["Ant", "Bee", "The Étoile", "Zed"])
        #expect(all.arranged(by: .dateAdded).map(\.id) == ["Bee", "The Étoile", "Ant", "Zed"])
        #expect(all.arranged(by: .title, searchText: " etoile ").map(\.id) == ["The Étoile"])
    }
}

/// A CBZ with two small pages.
private enum ComicBytes {
    struct Failure: Error {}

    static func make() async throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).cbz")
        defer { try? FileManager.default.removeItem(at: url) }
        let archive = try await Archive(url: url, accessMode: .create)
        for page in 1...2 {
            let data = try png(width: 20 * page, height: 30)
            try await archive.addEntry(
                with: "\(page).png",
                type: .file,
                uncompressedSize: Int64(data.count),
                compressionMethod: .none,
                provider: { position, size in data.subdata(in: Int(position)..<Int(position) + size) }
            )
        }
        return try Data(contentsOf: url)
    }

    private static func png(width: Int, height: Int) throws -> Data {
        let output = NSMutableData()
        guard
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let image = context.makeImage(),
            let destination = CGImageDestinationCreateWithData(
                output as CFMutableData, "public.png" as CFString, 1, nil)
        else { throw Failure() }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw Failure() }
        return output as Data
    }
}
