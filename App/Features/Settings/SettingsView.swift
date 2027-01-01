import Persistence
import SwiftUI

/// Settings tab: book sources and sync (P2.8), then *Library* (author names, collections, and series; P4.2, P4.3),
/// *Comic Sources* (the comics' own folders; P7),
/// *Appearance* (the app's colours outside the reader), *Storage*, and *About & Privacy* (P4.4), each a screen of its
/// own. See docs/UI_SPEC.md#settings.
struct SettingsView: View {
    @Environment(\.appEnvironment) private var environment
    @Environment(\.comicsSync) private var comicsSync
    @State private var sources: [LibrarySource] = []
    @State private var linking = SourceLinking()

    var body: some View {
        NavigationStack {
            Form {
                ThemedRows {
                    BookSourcesSection(sources: sources, state: linking)
                    librarySection
                }
            }
            .themedScreen()
            .linksSources(linking)
            .navigationTitle("Settings")
            .navigationDestination(for: SourceRoute.self) { route in
                switch route.content {
                case .books: SourceDetailView(sourceId: route.id)
                case .comics: SourceDetailView(sourceId: route.id).forComics(sync: comicsSync)
                }
            }
            .navigationDestination(for: SettingsRoute.self) { route in
                switch route {
                case .library: LibrarySettingsView()
                case .comicSources: ComicSourcesView().forComics(sync: comicsSync)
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
            NavigationLink("Comic Sources", value: SettingsRoute.comicSources)
            NavigationLink("Appearance", value: SettingsRoute.appearance)
            NavigationLink("Storage", value: SettingsRoute.storage)
            NavigationLink("About & Privacy", value: SettingsRoute.about)
        }
    }
}
