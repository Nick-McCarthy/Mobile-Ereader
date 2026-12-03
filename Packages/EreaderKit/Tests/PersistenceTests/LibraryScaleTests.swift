import Core
import Foundation
import Persistence
import Testing

/// The library's queries with 5 000 books (P6.2). The time limit is far above what they take on a phone (a few
/// hundred milliseconds to read and decode 5 000 rows), so only a real regression fails on a busy CI runner, such
/// as a query per row. Serialized, so the sorts don't compete with each other for the runner's CPU; other suites
/// (the sync at scale) still run alongside, which took a sort to 1.3 s in CI.
@Suite("Library at scale", .serialized)
struct LibraryScaleTests {
    static let bookCount = 5_000
    static let queryLimit = Duration.seconds(3)

    let repositories: DatabaseRepositories

    init() throws {
        repositories = DatabaseRepositories(database: try AppDatabase.inMemory())
    }

    /// Books with varied titles, authors, dates, and states, so every sort has work to do.
    static func books(count: Int, prefix: String = "book") -> [Book] {
        (0..<count).map { n in
            var book = Book(
                id: "\(prefix)-\(n)",
                sourceKind: n.isMultiple(of: 3) ? .local : .iCloud,
                title: "Title \((n * 7_919) % count)",
                authorRaw: "Author\(n % 700), Given\(n % 13)",
                dateAdded: Date(timeIntervalSince1970: 1_700_000_000 + Double(n))
            )
            book.authorFamily = "Author\(n % 700)"
            book.authorGiven = "Given\(n % 13)"
            book.publicationDateSort = n.isMultiple(of: 5) ? nil : 19_000_000 + n * 100
            book.lastOpenedAt = n.isMultiple(of: 4) ? Date(timeIntervalSince1970: 1_710_000_000 + Double(n)) : nil
            book.downloadState = n.isMultiple(of: 2) ? .downloaded : .notDownloaded
            return book
        }
    }

    @Test("Each sort of 5 000 books, both ways, takes under 3 s", arguments: LibrarySortOrder.allCases)
    func sorts(sort: LibrarySortOrder) async throws {
        try await repositories.books.save(Self.books(count: Self.bookCount))
        for reversed in [false, true] {
            let query = LibraryQuery(sort: sort, reversed: reversed, searchText: "")
            var count = 0
            let elapsed = try await ContinuousClock().measure {
                count = try await repositories.books.fetchLibrary(query).count
            }
            #expect(count == Self.bookCount)
            #expect(elapsed < Self.queryLimit, "\(sort), reversed \(reversed): \(elapsed)")
        }
    }

    @Test("Searching 5 000 books takes under 3 s")
    func search() async throws {
        try await repositories.books.save(Self.books(count: Self.bookCount))
        var found: [Book] = []
        let elapsed = try await ContinuousClock().measure {
            found = try await repositories.books.fetchLibrary(LibraryQuery(sort: .title, searchText: "author12"))
        }
        // Author12, and Author120…129: 11 of 700 authors, about 79 books.
        #expect(!found.isEmpty)
        #expect(found.allSatisfy { $0.authorRaw.hasPrefix("Author12") })
        #expect(elapsed < Self.queryLimit, "search: \(elapsed)")
    }

    @Test("Saving many books is one change for an observer")
    func batchSave() async throws {
        var iterator = repositories.books.observeLibrary(LibraryQuery(sort: .title)).makeAsyncIterator()
        #expect(try await iterator.next()?.isEmpty == true)
        try await repositories.books.save(Self.books(count: 200))
        #expect(try await iterator.next()?.count == 200)
    }

    @Test("A busy observer gets the newest library, not every change it missed")
    func observerSkipsToNewest() async throws {
        var iterator = repositories.books.observeLibrary(LibraryQuery(sort: .title)).makeAsyncIterator()
        #expect(try await iterator.next()?.isEmpty == true)

        // 50 transactions while the observer isn't reading.
        for book in Self.books(count: 50, prefix: "late") {
            try await repositories.books.save(book)
        }
        var received = 0
        var latest: [Book] = []
        while latest.count < 50, let next = try await iterator.next() {
            latest = next
            received += 1
        }
        #expect(latest.count == 50)
        // Without a limit on the buffer it would be 50, one per transaction.
        #expect(received < 25, "received \(received) lists")
    }
}
