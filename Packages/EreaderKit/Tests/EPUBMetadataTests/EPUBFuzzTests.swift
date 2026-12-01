import Core
import Foundation
import ReadiumZIPFoundation
import Testing

@testable import EPUBMetadata

/// Seeded fuzzing of the metadata parser (P6.1). Damaged copies of a valid book must be read or refused with an
/// error, locally and through the remote ZIP reader, never crash or hang. The seeds are fixed, so a failure
/// repeats on every run; the damage that caused it is in the failing test's arguments and its iteration number.
@Suite("EPUB parser fuzzing")
struct EPUBFuzzTests {
    static let iterations = 150

    @Test("Damaged books are read or refused", .timeLimit(.minutes(5)), arguments: [true, false])
    func damagedBooks(compressed: Bool) async throws {
        let original = try await Self.sampleBook(compressed: compressed)
        var random = SeededRandom(seed: compressed ? 0x5EED_0001 : 0x5EED_0002)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("fuzz-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("book.epub")

        var refused = 0
        for _ in 0..<Self.iterations {
            let damaged = Damage.apply(to: original, using: &random)
            try damaged.write(to: file)
            if (try? await EPUBMetadataReader.read(fileAt: file)) == nil { refused += 1 }
            let remote = try? await EPUBMetadataReader.read(remote: InMemoryReader(damaged)) { destination in
                try damaged.write(to: destination)
            }
            if remote == nil { refused += 1 }
        }
        // Most kinds of damage (cuts, a broken end of the archive) must be refused, so some always are.
        #expect(refused > 0)
    }

    @Test("Random and damaged XML is parsed or refused", .timeLimit(.minutes(2)))
    func damagedXML() {
        var random = SeededRandom(seed: 0x5EED_0003)
        let original = Data(EPUBFixture.package(metadata: Self.metadata, manifest: Self.manifest).utf8)
        for _ in 0..<500 {
            _ = Markup.parse(Damage.apply(to: original, using: &random), maxDepth: 32)
            _ = Markup.parse(Damage.randomBytes(count: random.next(upTo: 512), using: &random), maxDepth: 32)
        }
    }

    @Test("Damaged containers are refused or point inside the archive", .timeLimit(.minutes(2)))
    func damagedContainers() async throws {
        var random = SeededRandom(seed: 0x5EED_0004)
        let original = EPUBFixture.container(opfPath: "OEBPS/content.opf")
        for _ in 0..<Self.iterations {
            let container = Damage.apply(to: original, using: &random)
            let url = try await EPUBFixture.write([
                ("mimetype", Data("application/epub+zip".utf8)),
                ("META-INF/container.xml", container),
            ])
            defer { EPUBFixture.cleanUp(url) }
            let archive = try await EPUBArchive(fileURL: url, limits: .standard)
            if let path = try? await EPUBMetadataReader.packageDocumentPath(in: archive, limits: .standard) {
                #expect(!path.hasPrefix("/") && !path.split(separator: "/").contains(".."), "escaped: \(path)")
            }
        }
    }

    static let metadata = """
        <dc:title>Fuzzed Title</dc:title>
        <dc:creator opf:role="aut" opf:file-as="Author, An">An Author</dc:creator>
        <dc:date>1999-04-01</dc:date>
        <meta name="cover" content="cover"/>
        """
    static let manifest = """
        <item id="cover" href="images/cover.png" media-type="image/png"/>
        <item id="text" href="text.xhtml" media-type="application/xhtml+xml"/>
        """

    /// A small, valid book with a cover, as bytes.
    static func sampleBook(compressed: Bool) async throws -> Data {
        let url = try await EPUBFixture.book(
            package: EPUBFixture.package(version: "2.0", metadata: metadata, manifest: manifest),
            extra: [
                ("OEBPS/images/cover.png", try EPUBFixture.png(width: 60, height: 90)),
                ("OEBPS/text.xhtml", Data("<html><body><p>Text</p></body></html>".utf8)),
            ],
            compression: compressed ? .deflate : .none
        )
        defer { EPUBFixture.cleanUp(url) }
        return try Data(contentsOf: url)
    }
}

/// Ways to damage a file: changed, inserted, and removed bytes, a cut, and extreme values written into the end of
/// the archive, where a ZIP's sizes, counts, and offsets are.
enum Damage {
    static func apply(to data: Data, using random: inout SeededRandom) -> Data {
        var bytes = [UInt8](data)
        guard !bytes.isEmpty else { return data }
        switch random.next(upTo: 6) {
        case 0:
            for _ in 0...random.next(upTo: 8) {
                bytes[random.next(upTo: bytes.count)] = random.byte()
            }
        case 1:
            bytes.removeSubrange(random.next(upTo: bytes.count)...)
        case 2:
            let position = random.next(upTo: bytes.count + 1)
            bytes.insert(contentsOf: randomBytes(count: random.next(upTo: 64) + 1, using: &random), at: position)
        case 3:
            let start = random.next(upTo: bytes.count)
            let end = min(bytes.count, start + random.next(upTo: 256) + 1)
            bytes.removeSubrange(start..<end)
        case 4:
            // Sizes, counts, and offsets near the end: all ones, zero, or a value just past the file.
            let tail = min(bytes.count, 256)
            let position = bytes.count - tail + random.next(upTo: tail)
            let extremes: [UInt8] = [0xFF, 0x00, 0x7F, UInt8(truncatingIfNeeded: bytes.count + 1)]
            let value = extremes[random.next(upTo: extremes.count)]
            for offset in position..<min(bytes.count, position + 4) { bytes[offset] = value }
        default:
            // A run of one repeated byte, like a damaged block on a disk.
            let start = random.next(upTo: bytes.count)
            let end = min(bytes.count, start + random.next(upTo: 512) + 1)
            let value = random.byte()
            for offset in start..<end { bytes[offset] = value }
        }
        return Data(bytes)
    }

    static func randomBytes(count: Int, using random: inout SeededRandom) -> Data {
        Data((0..<count).map { _ in random.byte() })
    }
}

/// SplitMix64: a small generator whose output depends only on the seed, so fuzz runs repeat exactly.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }

    mutating func byte() -> UInt8 {
        UInt8(truncatingIfNeeded: next() as UInt64)
    }

    /// A number from 0 up to, but not including, `bound` (which must be positive).
    mutating func next(upTo bound: Int) -> Int {
        Int(next() % UInt64(bound))
    }
}

/// Serves a file's bytes as ranged reads, as a server that supports ranges would.
struct InMemoryReader: ByteRangeReading {
    let bytes: Data

    init(_ bytes: Data) {
        self.bytes = bytes
    }

    func length() async throws -> Int64 {
        Int64(bytes.count)
    }

    func read(_ range: Range<Int64>) async throws -> Data {
        let lower = Int(max(range.lowerBound, 0))
        let upper = Int(min(range.upperBound, Int64(bytes.count)))
        guard lower < upper else { return Data() }
        return bytes.subdata(in: lower..<upper)
    }
}
