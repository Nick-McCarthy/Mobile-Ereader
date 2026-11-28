import Foundation
import LibraryServices

/// Links a folder picked in Files as the iCloud Drive / Files source, then syncs it. Shared by Settings and the
/// library's empty state.
enum FolderLinking {
    /// Nil once it's linked; otherwise the message to show.
    @MainActor
    static func link(_ url: URL, environment: AppEnvironment?, sync: SyncCoordinator) async -> String? {
        guard let environment else { return nil }
        do {
            let source = try await environment.bookSources.linkFolder(at: url)
            await sync.sync(only: source.id)
            return nil
        } catch {
            return String(localized: "Choose a folder you can open in the Files app, then try again.")
        }
    }
}
