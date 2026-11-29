import Persistence
import SwiftUI

/// Settings tab: book sources and sync (P2.8), and *Library* for creating and managing collections and series
/// (P4.2); the author name format, storage, and privacy arrive later in Phase 4. See docs/UI_SPEC.md#settings.
struct SettingsView: View {
    @Environment(\.appEnvironment) private var environment
    @State private var sources: [LibrarySource] = []

    var body: some View {
        NavigationStack {
            Form {
                BookSourcesSection(sources: sources)
                librarySection
                // No "About" header: with the Library row above, the audit's larger text pushes a header here off
                // screen. P4.4 replaces this with an About & Privacy screen.
                Section {
                    InfoRow(label: "Version", value: Self.appVersion)
                }
            }
            .navigationTitle("Settings")
            .navigationDestination(for: SourceRoute.self) { route in
                SourceDetailView(sourceId: route.id)
            }
            .navigationDestination(for: SettingsRoute.self) { route in
                switch route {
                case .library: LibrarySettingsView()
                case .authorNames: AuthorFormatView()
                case .manage(let kind): ManageShelvesView(kind: kind)
                }
            }
        }
        .task {
            guard let environment else { return }
            do {
                for try await latest in environment.repositories.sources.observeSources() {
                    sources = latest
                }
            } catch {
                sources = []
            }
        }
    }

    /// One row to a screen of its own, so the top level stays within one screen (rows below the fold, or under the
    /// tab bar, can't be checked by the accessibility audit; see docs/UI_SPEC.md#settings).
    private var librarySection: some View {
        Section {
            NavigationLink("Library", value: SettingsRoute.library)
        }
    }

    private static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
    }
}
