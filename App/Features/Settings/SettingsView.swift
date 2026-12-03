import Persistence
import SwiftUI

/// Settings tab: book sources and sync (P2.8), then *Library* (author names, collections, and series; P4.2, P4.3),
/// *Appearance* (the app's colours outside the reader), *Storage*, and *About & Privacy* (P4.4), each a screen of its
/// own. See docs/UI_SPEC.md#settings.
struct SettingsView: View {
    @Environment(\.appEnvironment) private var environment
    @State private var sources: [LibrarySource] = []

    var body: some View {
        NavigationStack {
            Form {
                ThemedRows {
                    BookSourcesSection(sources: sources)
                    librarySection
                }
            }
            .themedScreen()
            .navigationTitle("Settings")
            .navigationDestination(for: SourceRoute.self) { route in
                SourceDetailView(sourceId: route.id)
            }
            .navigationDestination(for: SettingsRoute.self) { route in
                switch route {
                case .library: LibrarySettingsView()
                case .appearance: AppearanceView()
                case .authorNames: AuthorFormatView()
                case .storage: StorageSettingsView()
                case .about: AboutPrivacyView()
                case .licences: LicencesView()
                case .licence(let package): LicenceTextView(package: package)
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

    /// A row per group, each to a screen of its own, so the top level stays within one screen (rows below the
    /// fold, or under the tab bar, can't be checked by the accessibility audit; see docs/UI_SPEC.md#settings).
    private var librarySection: some View {
        Section {
            NavigationLink("Library", value: SettingsRoute.library)
            NavigationLink("Appearance", value: SettingsRoute.appearance)
            NavigationLink("Storage", value: SettingsRoute.storage)
            NavigationLink("About & Privacy", value: SettingsRoute.about)
        }
    }
}
