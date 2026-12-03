import BookStorage
import Core
import CoreGraphics
import Foundation
import ImageIO
import LibraryServices
import Persistence
import RemoteSources
import RemoteSourcesTesting
import Testing

/// A first sync of 1 000 books, each with a large cover (P6.2). Every cover is decoded and made into a thumbnail,
/// which is where memory would pile up if decoded images or archives outlived their book. The limits are far
/// above what the sync needs, so only a real regression fails on a busy CI runner.
@Suite("Sync at scale")
struct SyncScaleTests {
    static let bookCount = 1_000
    /// How much the process's peak memory may grow during the sync. One decoded 1 200 × 1 800 cover is about
    /// 8.6 MB, and four books are read at once.
    static let peakGrowthLimit = 250 * 1_024 * 1_024
    static let timeLimit = Duration.seconds(180)

    @Test("1 000 books sync without a memory spike", .timeLimit(.minutes(5)))
    func thousandBooks() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = BookFileStore(
            applicationSupport: root.appendingPathComponent("Support", isDirectory: true),
            caches: root.appendingPathComponent("Caches", isDirectory: true)
        )
        let repositories = DatabaseRepositories(database: try AppDatabase.inMemory())
        let remote = FakeRemoteSource(kind: .dropbox, supportsRangedReads: true)
        let source = LibrarySource(kind: .dropbox, rootId: "", rootDisplayPath: "/")
        try await repositories.sources.addSource(source)
        // One book's bytes for every file: the fake keeps them in memory, and shared bytes keep that small.
        let book = try await EPUBBytes.make(title: "Scale", author: "Writer, A.", cover: try Self.png(1_200, 1_800))
        for n in 0..<Self.bookCount {
            await remote.putFile("/Books/Shelf \(n % 20)/Book \(n).epub", data: book)
        }
        let engine = SyncEngine(
            books: repositories.books,
            series: repositories.series,
            sources: repositories.sources,
            files: files
        )

        let peakBefore = Self.peakMemory()
        var outcomes: [LibrarySource.ID: SyncOutcome] = [:]
        let elapsed = try await ContinuousClock().measure {
            outcomes = try await engine.sync([SyncTarget(source: source, remote: remote)])
        }
        let growth = Self.peakMemory() - peakBefore

        #expect(outcomes[source.id] == .synced)
        let synced = try await repositories.books.books(inSource: source.id)
        #expect(synced.count == Self.bookCount)
        #expect(synced.allSatisfy { $0.title == "Scale" && $0.coverPath != nil })
        #expect(growth < Self.peakGrowthLimit, "peak memory grew \(growth / 1_048_576) MB")
        #expect(elapsed < Self.timeLimit, "took \(elapsed)")
    }

    /// The process's peak resident memory so far, in bytes (macOS reports `ru_maxrss` in bytes).
    static func peakMemory() -> Int {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return usage.ru_maxrss
    }

    /// A PNG of the given size, with a gradient so it doesn't compress to nothing.
    static func png(_ width: Int, _ height: Int) throws -> Data {
        guard
            let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else { throw ImageError() }
        let colours = [
            CGColor(red: 0.1, green: 0.3, blue: 0.6, alpha: 1),
            CGColor(red: 0.9, green: 0.6, blue: 0.2, alpha: 1),
        ]
        guard
            let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: colours as CFArray,
                locations: [0, 1]
            )
        else { throw ImageError() }
        context.drawLinearGradient(
            gradient,
            start: .zero,
            end: CGPoint(x: width, y: height),
            options: []
        )
        guard let image = context.makeImage() else { throw ImageError() }
        let output = NSMutableData()
        let type = "public.png" as CFString
        guard let destination = CGImageDestinationCreateWithData(output as CFMutableData, type, 1, nil) else {
            throw ImageError()
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw ImageError() }
        return output as Data
    }

    struct ImageError: Error {}
}
