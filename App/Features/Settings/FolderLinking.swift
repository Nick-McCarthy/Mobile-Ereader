import Core
import Foundation
import LibraryServices

/// Links a folder picked in Files as the iCloud Drive / Files source of books or comics, then syncs it. Shared by
/// Settings and the empty states of the Library and Comics tabs.
enum FolderLinking {
    /// Nil once it's linked; otherwise the message to show.
    @MainActor
    static func link(
        _ url: URL,
        content: LibraryContent = .books,
        environment: AppEnvironment?,
        sync: SyncCoordinator
    ) async -> String? {
        guard let environment else { return nil }
        do {
            let source = try await environment.sources(for: content).linking.linkFolder(at: url)
            await sync.sync(only: source.id)
            return nil
        } catch {
            return String(localized: "Choose a folder you can open in the Files app, then try again.")
        }
    }
}
