import SwiftUI

/// A screen Settings pushes.
enum SettingsRoute: Hashable {
    case library
    case manage(CollectionsTabMode)
}

/// Settings › Library (P4.2): *Create Collection…* and *Create Series…* (the Collections tab's name prompt), and the
/// *Manage Collections* / *Manage Series* lists. The author name format joins it in P4.3. See docs/UI_SPEC.md#settings.
struct LibrarySettingsView: View {
    @State private var prompt: ShelfNamePrompt?

    var body: some View {
        Form {
            Section {
                // Text only: a Form button with an icon is reported as clipped at large Dynamic Type sizes.
                Button("Create Collection…") { prompt = .newCollection }
                Button("Create Series…") { prompt = .newSeries }
            }
            Section {
                NavigationLink("Manage Collections", value: SettingsRoute.manage(.collections))
                NavigationLink("Manage Series", value: SettingsRoute.manage(.series))
            }
        }
        .navigationTitle("Library")
        .modifier(ShelfEditing(prompt: $prompt, deletion: .constant(nil)))
    }
}
