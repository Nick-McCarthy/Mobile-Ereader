import Core
import LibraryServices
import Observation
import Persistence

/// Runs syncs for Settings (*Sync Now*, *Sync This Source*), pull-to-refresh, and the library banner, and keeps
/// the latest progress of each source for them to show. One sync at a time. The books and the comics have one each,
/// so either can sync, or be unlinked, without the other (`View.forComics`). See docs/UI_SPEC.md#settings.
@MainActor
@Observable
final class SyncCoordinator {
    /// The latest progress of each source in the current (or last) sync.
    private(set) var progress: [LibrarySource.ID: SyncProgress] = [:]
    private(set) var isSyncing = false
    private var running: Task<Void, Never>?

    private let engine: any LibrarySyncing
    private let bookSources: BookSources

    init(engine: any LibrarySyncing, bookSources: BookSources) {
        self.engine = engine
        self.bookSources = bookSources
    }

    /// The source being synced right now, if any, for the banner.
    var current: SyncProgress? {
        progress.values.first { progress in
            if case .finished = progress.phase { return false }
            return true
        }
    }

    /// Syncs every linked source, or only `sourceId`, and returns when it's done. Does nothing while a sync is
    /// already running.
    func sync(only sourceId: LibrarySource.ID? = nil) async {
        guard !isSyncing else { return }
        isSyncing = true
        // Everything runs in `running` from the start, so `cancel()` and `reset()` can't miss a sync that is
        // still looking up its sources (audit F2-C1).
        let task = Task { await self.runSync(only: sourceId) }
        running = task
        await task.value
        running = nil
        isSyncing = false
    }

    private func runSync(only sourceId: LibrarySource.ID?) async {
        let linked = (try? await bookSources.linkedSources()) ?? []
        let targets = bookSources.syncTargets(for: linked.filter { sourceId == nil || $0.id == sourceId })
        guard !targets.isEmpty, !Task.isCancelled else { return }
        progress = [:]
        // Cancelling this task ends the stream, which cancels the engine's sync.
        for await update in engine.run(targets) {
            progress[update.sourceId] = update
        }
        await bookSources.saveRefreshedBookmarks(targets)
    }

    /// Stops the running sync. What was saved so far stays; the next sync carries on from there.
    func cancel() {
        running?.cancel()
    }

    /// Stops the running sync, waits for it to end, and forgets every source's progress, for *Delete All App
    /// Data* (P4.4): returns only once the engine itself has stopped writing (audit F2-C1).
    func reset() async {
        running?.cancel()
        await running?.value
        await engine.cancelAndWait()
        progress = [:]
    }
}
