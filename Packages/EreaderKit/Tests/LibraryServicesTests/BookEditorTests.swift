import BookStorage
import Core
import CoreGraphics
import Foundation
import ImageIO
import LibraryServices
import Persistence
import Testing

@Suite("Editing and removing books")
struct BookEditorTests {
    let root: URL
    let files: BookFileStore
    let repositories: DatabaseRepositories
    let importer: LocalBookImporter
    let editor: BookEditor

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        files = BookFileStore(
            applicationSupport: root.appendingPathComponent("Support", isDirectory: true),
            caches: root.appendingPathComponent("Caches", isDirectory: true)
        )
        repositories = DatabaseRepositories(database: try AppDatabase.inMemory())
        importer = LocalBookImporter(books: repositories.books, series: repositories.series, files: files)
        editor = BookEditor(books: repositories.books, files: files)
    }

    private func cleanUp() {
        try? FileManager.default.removeItem(at: root)
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    private func imported(author: String = "Ursula K. Le Guin") async throws -> Book {
        let url = root.appendingPathComponent("\(UUID().uuidString).epub")
        try await EPUBBytes.make(title: "The Tombs of Atuan", author: author).write(to: url)
        return try await importer.importBook(from: url)
    }

    private func stored(_ id: Book.ID) async throws -> Book {
        try #require(try await repositories.books.book(id: id))
    }

    /// A small PNG, as Photos or Files would hand over.
    private func png(width: Int = 40, height: Int = 60) throws -> Data {
        let context = try #require(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    @Test("Saving marks only the changed fields edited and updates their sort keys")
    func saveChangedFields() async throws {
        defer { cleanUp() }
        let book = try await imported()
        var details = BookDetails(book)
        let expected = BookDetails(
            title: "The Tombs of Atuan",
            author: "Ursula K. Le Guin",
            authorFormat: .firstLast,
            publicationDate: ""
        )
        #expect(details == expected)

        details.title = "  Tombs  "
        details.publicationDate = "1971-09"
        let saved = try await editor.save(details, for: book.id)

        #expect(saved.title == "Tombs")
        #expect(saved.titleSort == "tombs")
        #expect(saved.publicationDate == "1971-09")
        #expect(saved.publicationDateSort == 1971_0900)
        #expect(saved.userEditedFields == [.title, .publicationDate])
        #expect(saved.isUserEdited)
        #expect(saved.authorRaw == "Ursula K. Le Guin")
        #expect(try await stored(book.id) == saved)
    }

    @Test("Changing the author's stored format counts as an edit; an empty title or author becomes the placeholder")
    func authorAndPlaceholders() async throws {
        defer { cleanUp() }
        let book = try await imported()
        #expect(book.authorFamily == "Le Guin")
        var details = BookDetails(book)
        details.authorFormat = .unknown
        let saved = try await editor.save(details, for: book.id)
        #expect(saved.authorStoredFormat == .unknown)
        #expect(saved.authorRaw == "Ursula K. Le Guin")
        #expect(saved.userEditedFields == [.author])

        details.title = " "
        details.author = ""
        let cleared = try await editor.save(details, for: book.id)
        #expect(cleared.titleIsPlaceholder && cleared.title == Placeholders.title)
        #expect(cleared.authorIsPlaceholder && cleared.authorRaw == Placeholders.author)
        #expect(BookDetails(cleared).title.isEmpty && BookDetails(cleared).author.isEmpty)
        #expect(cleared.userEditedFields == [.title, .author])
    }

    @Test("A malformed date is refused; a date the file wrote differently saves untouched")
    func dates() async throws {
        defer { cleanUp() }
        let book = try await imported()
        for bad in ["71", "1971-13", "1971/09/01", "September 1971", "1971-9"] {
            var details = BookDetails(book)
            details.publicationDate = bad
            await #expect(throws: BookEditError.invalidDate) { try await editor.save(details, for: book.id) }
        }
        try await repositories.books.updateBook(id: book.id) { $0.publicationDate = "1971-09-01T00:00:00Z" }
        var details = BookDetails(try await stored(book.id))
        details.title = "Tombs"
        let saved = try await editor.save(details, for: book.id)
        #expect(saved.publicationDate == "1971-09-01T00:00:00Z")
        #expect(saved.userEditedFields == [.title])
    }

    @Test("A picked cover is downscaled and replaces the last one; Reset goes back to the file's cover")
    func covers() async throws {
        defer { cleanUp() }
        let book = try await imported()
        let original = try files.saveCover(try png(), bookId: book.id)
        try await repositories.books.updateBook(id: book.id) { $0.coverPath = original }

        let first = try await editor.setCover(imageData: try png(width: 2_000, height: 3_000), for: book.id)
        let firstPath = try #require(first.coverPath)
        #expect(firstPath != original)
        #expect(first.userEditedFields == [.cover])
        let source = try #require(CGImageSourceCreateWithURL(files.url(forCoverPath: firstPath) as CFURL, nil))
        let size = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(size[kCGImagePropertyPixelHeight] as? Int == 600)

        let second = try await editor.setCover(imageData: try png(), for: book.id)
        #expect(second.coverPath != firstPath)
        #expect(!exists(files.url(forCoverPath: firstPath)))

        await #expect(throws: BookEditError.notAnImage) {
            try await editor.setCover(imageData: Data("not an image".utf8), for: book.id)
        }

        let reset = try await editor.resetCover(for: book.id)
        #expect(reset.coverPath == original)
        #expect(reset.userEditedFields.isEmpty)
        #expect(!reset.isUserEdited)
        #expect(!exists(files.url(forCoverPath: try #require(second.coverPath))))
        #expect(exists(files.url(forCoverPath: original)))
    }

    @Test("Reverting reads the file's metadata again and drops every edit")
    func revertLocal() async throws {
        defer { cleanUp() }
        let book = try await imported()
        var details = BookDetails(book)
        details.title = "Something Else"
        details.author = "Nobody"
        details.publicationDate = "2000"
        try await editor.save(details, for: book.id)
        try await editor.setCover(imageData: try png(), for: book.id)

        let reverted = try await editor.revertToFileMetadata(for: book.id)
        #expect(reverted.title == "The Tombs of Atuan")
        #expect(reverted.authorRaw == "Ursula K. Le Guin")
        #expect(reverted.publicationDate == nil)
        #expect(reverted.coverPath == nil)
        #expect(reverted.userEditedFields.isEmpty)
        #expect(!reverted.isUserEdited)
    }

    @Test("Reverting a book that isn't on the device makes the next sync refresh it")
    func revertRemote() async throws {
        defer { cleanUp() }
        let source = LibrarySource(kind: .dropbox, rootId: "", rootDisplayPath: "/")
        try await repositories.sources.addSource(source)
        var book = Book(sourceKind: .dropbox, title: "Anathem", authorRaw: "Neal Stephenson")
        book.sourceId = source.id
        book.remoteId = "/Anathem.epub"
        book.remoteVersion = "v3"
        try await repositories.books.save(book)
        var details = BookDetails(book)
        details.title = "Anathem (edited)"
        try await editor.save(details, for: book.id)

        let reverted = try await editor.revertToFileMetadata(for: book.id)
        #expect(reverted.remoteVersion == nil)
        #expect(reverted.userEditedFields.isEmpty)
        // Kept until the sync brings the file's title back.
        #expect(reverted.title == "Anathem (edited)")
    }

    @Test("Local imports and detached books can be removed; a linked source's book can't")
    func remove() async throws {
        defer { cleanUp() }
        let local = try await imported()
        let file = files.url(forBookPath: try #require(local.localFilePath))
        #expect(BookEditor.canRemoveFromLibrary(local))
        try await editor.removeFromLibrary(local.id)
        #expect(try await repositories.books.book(id: local.id) == nil)
        #expect(!exists(file))

        let source = LibrarySource(kind: .dropbox, rootId: "", rootDisplayPath: "/")
        try await repositories.sources.addSource(source)
        var linked = Book(sourceKind: .dropbox, title: "Anathem", authorRaw: "Neal Stephenson")
        linked.sourceId = source.id
        try await repositories.books.save(linked)
        #expect(!BookEditor.canRemoveFromLibrary(linked))
        await #expect(throws: BookEditError.cantRemove) { try await editor.removeFromLibrary(linked.id) }

        let detached = Book(sourceKind: .dropbox, title: "Seveneves", authorRaw: "Neal Stephenson")
        try await repositories.books.save(detached)
        #expect(detached.isDetached && BookEditor.canRemoveFromLibrary(detached))
        try await editor.removeFromLibrary(detached.id)
        #expect(try await repositories.books.book(id: detached.id) == nil)
    }
}
