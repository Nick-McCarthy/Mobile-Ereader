import Foundation
import Testing

@testable import EPUBMetadata

@Suite("Comic archive")
struct ComicArchiveTests {
    @Test("Pages come in natural order with their sizes; everything that isn't a page is left out")
    func pages() async throws {
        let small = try EPUBFixture.png(width: 40, height: 60)
        let tall = try EPUBFixture.png(width: 30, height: 300)
        let url = try await EPUBFixture.write([
            ("Chapter/10.png", small),
            ("Chapter/2.PNG", tall),
            ("__MACOSX/Chapter/._2.png", small),
            ("Chapter/.hidden.png", small),
            ("Chapter/3.jpg", Data("not a picture".utf8)),
            ("ComicInfo.xml", Data("<ComicInfo/>".utf8)),
            ("Chapter/page.svg", Data("<svg/>".utf8)),
        ])
        defer { EPUBFixture.cleanUp(url) }

        let archive = try await ComicArchive(fileAt: url)
        let pages = try await archive.pages()
        #expect(pages.map(\.path) == ["Chapter/2.PNG", "Chapter/10.png"])
        #expect(pages.map(\.width) == [30, 40])
        #expect(pages.map(\.height) == [300, 60])
        #expect(pages.allSatisfy { $0.mediaType == "image/png" })
        #expect(try await archive.data(for: pages[1]) == small)
    }

    @Test("Pages asked for at once are all read")
    func concurrentReads() async throws {
        let files = try (1...12).map { ("\($0).png", try EPUBFixture.png(width: $0 * 10, height: 20)) }
        let url = try await EPUBFixture.write(files)
        defer { EPUBFixture.cleanUp(url) }
        let archive = try await ComicArchive(fileAt: url)
        let pages = try await archive.pages()
        #expect(pages.count == 12)

        try await withThrowingTaskGroup(of: (Int, Data).self) { group in
            for (index, page) in pages.enumerated() {
                group.addTask { (index, try await archive.data(for: page)) }
            }
            for try await (index, data) in group {
                #expect(data == files[index].1)
            }
        }
    }

    @Test("A file that isn't an archive, and one without pictures, can't be read")
    func unreadable() async throws {
        let empty = try await EPUBFixture.write([("readme.txt", Data("no pages".utf8))])
        defer { EPUBFixture.cleanUp(empty) }
        let archive = try await ComicArchive(fileAt: empty)
        await #expect(throws: ComicArchiveError.unreadable) { try await archive.pages() }

        let text = empty.deletingLastPathComponent().appendingPathComponent("text.cbz")
        try Data("not a zip".utf8).write(to: text)
        await #expect(throws: ComicArchiveError.unreadable) { _ = try await ComicArchive(fileAt: text) }
    }

    @Test("Pages over the limits are left out")
    func limits() async throws {
        let url = try await EPUBFixture.write(
            [
                ("1.png", try EPUBFixture.png(width: 10, height: 10)),
                ("2.png", try EPUBFixture.png(width: 200, height: 200)),
                ("3.png", Data(count: 60_000)),
            ],
            compression: .none
        )
        defer { EPUBFixture.cleanUp(url) }
        var limits = EPUBLimits.comic
        limits.maxImagePixels = 10_000
        limits.maxEntryBytes = 50_000
        let pages = try await ComicArchive(fileAt: url, limits: limits).pages()
        #expect(pages.map(\.path) == ["1.png"])
    }

    @Test("The cover is the first page; a tall strip is cut to its top")
    func cover() async throws {
        let url = try await EPUBFixture.write(
            [
                ("2.png", try EPUBFixture.png(width: 10, height: 10)),
                ("1.png", try EPUBFixture.png(width: 400, height: 4_000)),
            ],
            // Stored: a plain picture this big compresses past the zip-bomb limit.
            compression: .none
        )
        defer { EPUBFixture.cleanUp(url) }
        let cover = try #require(try await ComicCoverReader.read(fileAt: url))
        let size = try #require(EPUBFixture.pixelSize(of: cover))
        #expect(size.width == 400)
        #expect(size.height == 600)
    }
}
