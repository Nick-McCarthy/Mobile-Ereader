import Persistence
import SwiftUI

/// Settings tab: book sources and sync (P2.8), and creating and managing collections and series (P4.2); the author
/// name format, storage, and privacy arrive later in Phase 4. See docs/UI_SPEC.md#settings.
struct SettingsView: View {
    @Environment(\.appEnvironment) private var environment
    @State private var sources: [LibrarySource] = []
    @State private var prompt: ShelfNamePrompt?

    var body: some View {
        NavigationStack {
            Form {
                BookSourcesSection(sources: sources)
                librarySection
                Section {
                    InfoRow(label: "Version", value: Self.appVersion)
                } header: {
                    Text("About").foregroundStyle(.secondaryText)
                }
            }
            .navigationTitle("Settings")
            .navigationDestination(for: SourceRoute.self) { route in
                SourceDetailView(sourceId: route.id)
            }
            .navigationDestination(for: CollectionsTabMode.self) { kind in
                ManageShelvesView(kind: kind)
            }
            .modifier(ShelfEditing(prompt: $prompt, deletion: .constant(nil)))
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

    private var librarySection: some View {
        Section {
            // Text only: a Form button with an icon is reported as clipped at large Dynamic Type sizes.
            Button("Create Collection…") { prompt = .newCollection }
            Button("Create Series…") { prompt = .newSeries }
            NavigationLink("Manage Collections", value: CollectionsTabMode.collections)
            NavigationLink("Manage Series", value: CollectionsTabMode.series)
        } header: {
            Text("Library").foregroundStyle(.secondaryText)
        }
    }

    private static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
    }
}
