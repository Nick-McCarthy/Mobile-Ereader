import Core
import SwiftUI

/// A screen Settings pushes.
enum SettingsRoute: Hashable {
    case library
    case comicSources
    case appearance
    case authorNames
    case storage
    case about
    case licences
    case licence(Acknowledgement)
    case manage(CollectionsTabMode)
}

/// Settings › Library: *Author Names* (the author name format, P4.3), then *Create Collection…* and *Create
/// Series…* (the Collections tab's name prompt) and the *Manage Collections* / *Manage Series* lists (P4.2).
/// See docs/UI_SPEC.md#settings.
struct LibrarySettingsView: View {
    @AppStorage(AuthorDisplayFormat.storageKey) private var authorFormat = AuthorDisplayFormat.asStored
    @State private var prompt: ShelfNamePrompt?

    var body: some View {
        Form {
            ThemedRows {
                Section {
                    // A row to its own screen, so this one stays within the screen for the accessibility audit.
                    NavigationLink(value: SettingsRoute.authorNames) {
                        LabeledContent("Author Names") {
                            Text(authorFormat.title).foregroundStyle(.secondaryText)
                        }
                    }
                }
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
        }
        .themedScreen()
        .navigationTitle("Library")
        .modifier(ShelfEditing(prompt: $prompt, deletion: .constant(nil)))
    }
}
