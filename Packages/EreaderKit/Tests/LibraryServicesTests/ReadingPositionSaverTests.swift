import Core
import Foundation
import Persistence
import Testing

@testable import LibraryServices

/// A sleep that lasts until the test releases it, and reports each start, so the debounce test needs no timing.
private actor ManualSleep {
    private var sleepers: [CheckedContinuation<Void, Never>] = []
    private let started: AsyncStream<Void>.Continuation
    nonisolated let starts: AsyncStream<Void>

    init() {
        (starts, started) = AsyncStream<Void>.makeStream()
    }

    func sleep() async {
        await withCheckedContinuation { continuation in
            sleepers.append(continuation)
            started.yield()
        }
    }

    func release() {
        for sleeper in sleepers { sleeper.resume() }
        sleepers = []
    }
}

@Suite("Saving the reading position")
struct ReadingPositionSaverTests {
    let repositories: DatabaseRepositories

    init() async throws {
        repositories = DatabaseRepositories(database: try AppDatabase.inMemory())
        try await repositories.books.save(Book(id: "book", sourceKind: .local, title: "Book", authorRaw: "A"))
    }

    private func saved() async throws -> (String?, Double?) {
        let position = try await repositories.readingPositions.position(forBook: "book")
        let book = try await repositories.books.book(id: "book")
        return (position?.locatorJSON, book?.progression)
    }

    @Test("A quick run of changes saves only the last, once the reader rests")
    func debounces() async throws {
        let clock = ManualSleep()
        let saver = ReadingPositionSaver(bookId: "book", positions: repositories.readingPositions) { _ in
            await clock.sleep()
        }
        await saver.update(locatorJSON: #"{"page":1}"#, progression: 0.1)
        await saver.update(locatorJSON: #"{"page":2}"#, progression: 0.2)
        var starts = clock.starts.makeAsyncIterator()
        _ = await starts.next()
        _ = await starts.next()
        #expect(try await saved().0 == nil, "Nothing is saved while the reader is still moving")

        await clock.release()
        await saver.settle()
        let (locator, progression) = try await saved()
        #expect(locator == #"{"page":2}"#)
        #expect(progression == 0.2)
        #expect(await saver.savedLocatorJSON() == #"{"page":2}"#)
    }

    @Test("Flushing saves the latest change at once, and a second flush has nothing to save")
    func flushes() async throws {
        let saver = ReadingPositionSaver(bookId: "book", positions: repositories.readingPositions, delay: .seconds(60))
        #expect(await saver.savedLocatorJSON() == nil)
        await saver.update(locatorJSON: #"{"page":3}"#, progression: 0.3)

        await saver.flush()

        #expect(try await saved().0 == #"{"page":3}"#)
        #expect(try await saved().1 == 0.3)
        try await repositories.readingPositions.savePosition(
            ReadingPosition(bookId: "book", locatorJSON: #"{"page":9}"#),
            progression: 0.9
        )
        await saver.flush()
        #expect(try await saved().0 == #"{"page":9}"#)
    }
}
