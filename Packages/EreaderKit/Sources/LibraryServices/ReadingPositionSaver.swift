import Core
import Foundation
import Persistence

/// Saves where the reader is in one book: each location change is saved once the reader has rested on it for
/// `delay` (about a second), and `flush()` saves at once when the reader closes or the app backgrounds.
/// See docs/READER.md#back-button.
public actor ReadingPositionSaver {
    public let bookId: Book.ID
    private let positions: any ReadingPositionRepository
    private let delay: Duration
    private let sleep: @Sendable (Duration) async throws -> Void
    private var pending: (locatorJSON: String, progression: Double)?
    private var timer: Task<Void, Never>?
    /// The most recent wait, kept after it ends so tests can await its save.
    private var latestTimer: Task<Void, Never>?

    /// `sleep` waits out the delay; tests pass one they release themselves, so they don't depend on timing.
    public init(
        bookId: Book.ID,
        positions: any ReadingPositionRepository,
        delay: Duration = .seconds(1),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.bookId = bookId
        self.positions = positions
        self.delay = delay
        self.sleep = sleep
    }

    /// The saved location (a serialised Readium `Locator`) to reopen the book at, if any.
    public func savedLocatorJSON() async -> String? {
        try? await positions.position(forBook: bookId)?.locatorJSON
    }

    /// Records a new location and restarts the wait; only the last of a quick run of changes is saved.
    public func update(locatorJSON: String, progression: Double) {
        pending = (locatorJSON, progression)
        timer?.cancel()
        let (delay, sleep) = (delay, sleep)
        let task = Task { [weak self] in
            try? await sleep(delay)
            guard !Task.isCancelled else { return }
            await self?.timerFired()
        }
        timer = task
        latestTimer = task
    }

    /// Waits until the latest wait has ended and, if it ran out, its save is done. For tests.
    func settle() async {
        await latestTimer?.value
    }

    /// Saves the latest location now, if it isn't saved yet.
    public func flush() async {
        timer?.cancel()
        timer = nil
        await save()
    }

    /// The wait ended. The timer isn't cancelled here: it runs the save, and a cancelled task's database write
    /// would throw.
    private func timerFired() async {
        timer = nil
        await save()
    }

    private func save() async {
        guard let pending else { return }
        self.pending = nil
        let position = ReadingPosition(bookId: bookId, locatorJSON: pending.locatorJSON)
        // A failed save loses at most this location: the next change or close tries again.
        do {
            try await positions.savePosition(position, progression: pending.progression)
        } catch {
            if self.pending == nil { self.pending = pending }
        }
    }
}
