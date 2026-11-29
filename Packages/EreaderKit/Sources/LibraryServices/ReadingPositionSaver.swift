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
    private var pending: (locatorJSON: String, progression: Double)?
    private var timer: Task<Void, Never>?

    public init(bookId: Book.ID, positions: any ReadingPositionRepository, delay: Duration = .seconds(1)) {
        self.bookId = bookId
        self.positions = positions
        self.delay = delay
    }

    /// The saved location (a serialised Readium `Locator`) to reopen the book at, if any.
    public func savedLocatorJSON() async -> String? {
        try? await positions.position(forBook: bookId)?.locatorJSON
    }

    /// Records a new location and restarts the wait; only the last of a quick run of changes is saved.
    public func update(locatorJSON: String, progression: Double) {
        pending = (locatorJSON, progression)
        timer?.cancel()
        let delay = delay
        timer = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.timerFired()
        }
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
