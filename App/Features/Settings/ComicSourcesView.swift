import Core
import Persistence
import SwiftUI

/// Settings › Comic Sources (P7): how to lay out a comics folder, then the services to link one from, apart from the
/// books' (Settings › Book Sources). Shown with `View.forComics`. See docs/COMICS.md#screens.
struct ComicSourcesView: View {
    @Environment(\.appEnvironment) private var environment
    @State private var sources: [LibrarySource] = []

    var body: some View {
        Form {
            ThemedRows {
                Section {
                    Text(ComicFolderExample.instructions)
                        .fixedSize(horizontal: false, vertical: true)
                    ComicFolderExample()
                } header: {
                    Text("How to Set Up Your Folder").foregroundStyle(.secondaryText)
                }
                BookSourcesSection(sources: sources)
            }
        }
        .themedScreen()
        .navigationTitle("Comic Sources")
        .task {
            guard let environment else { return }
            do {
                for try await latest in environment.sources(for: .comics).repository.observeSources() {
                    sources = latest
                }
            } catch {
                sources = []
            }
        }
    }
}
