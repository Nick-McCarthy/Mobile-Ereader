import Foundation
import Testing

@testable import EPUBMetadata

@Suite("EPUB readability check before opening")
struct EPUBReadabilityTests {
    private func book(extra: [(String, Data)] = []) async throws -> URL {
        let package = EPUBFixture.package(version: "3.0", metadata: "<dc:title>Plain</dc:title>")
        return try await EPUBFixture.book(package: package, extra: extra)
    }

    private func encryption(_ algorithms: [String]) -> Data {
        let entries = algorithms.enumerated().map { index, algorithm in
            """
            <enc:EncryptedData>
              <enc:EncryptionMethod Algorithm="\(algorithm)"/>
              <enc:CipherData><enc:CipherReference URI="OEBPS/file\(index)"/></enc:CipherData>
            </enc:EncryptedData>
            """
        }
        return Data(
            """
            <?xml version="1.0"?>
            <encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container"
                xmlns:enc="http://www.w3.org/2001/04/xmlenc#">\(entries.joined())</encryption>
            """.utf8
        )
    }

    @Test("A plain EPUB is readable")
    func plain() async throws {
        let url = try await book()
        defer { EPUBFixture.cleanUp(url) }
        #expect(await EPUBReadability.check(fileAt: url) == .readable)
    }

    @Test("Font obfuscation alone doesn't count as DRM")
    func fontObfuscation() async throws {
        let url = try await book(extra: [
            (
                "META-INF/encryption.xml",
                encryption(["http://www.idpf.org/2008/embedding", "http://ns.adobe.com/pdf/enc#RC"])
            )
        ])
        defer { EPUBFixture.cleanUp(url) }
        #expect(await EPUBReadability.check(fileAt: url) == .readable)
    }

    @Test(
        "LCP, Adobe, and encrypted content are DRM",
        arguments: [
            ("META-INF/license.lcpl", Data("{}".utf8)),
            ("META-INF/rights.xml", Data("<rights/>".utf8)),
        ]
    )
    func drmFiles(path: String, contents: Data) async throws {
        let url = try await book(extra: [(path, contents)])
        defer { EPUBFixture.cleanUp(url) }
        #expect(await EPUBReadability.check(fileAt: url) == .drmProtected)
    }

    @Test("An encryption.xml with a content cipher is DRM")
    func encryptedContent() async throws {
        let url = try await book(extra: [
            (
                "META-INF/encryption.xml",
                encryption(["http://www.idpf.org/2008/embedding", "http://www.w3.org/2001/04/xmlenc#aes256-cbc"])
            )
        ])
        defer { EPUBFixture.cleanUp(url) }
        #expect(await EPUBReadability.check(fileAt: url) == .drmProtected)
    }

    @Test("Text that isn't a ZIP, or a ZIP without a package document, is unreadable")
    func unreadable() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let text = directory.appendingPathComponent("book.epub")
        try Data("not a book".utf8).write(to: text)
        #expect(await EPUBReadability.check(fileAt: text) == .unreadable)

        let empty = try await EPUBFixture.write([("mimetype", Data("application/epub+zip".utf8))])
        defer { EPUBFixture.cleanUp(empty) }
        #expect(await EPUBReadability.check(fileAt: empty) == .unreadable)
    }
}
