import Core
import Persistence
import SwiftUI

/// Settings › Comic Sources (P7): how to lay out a comics folder, and the services to link one from, apart from the
/// books' (Settings › Book Sources). The guide comes first until a folder is linked, then folds into a row below the
/// sources. Shown with `View.forComics`. See docs/COMICS.md#screens.
struct ComicSourcesView: View {
    @Environment(\.appEnvironment) private var environment
    /// Nil until the first read, so the guide doesn't show and move when a folder is already linked.
    @State private var sources: [LibrarySource]?
    @State private var showsGuide = false
    @State private var linking = SourceLinking()

    var body: some View {
        Form {
            ThemedRows {
                if let sources {
                    if sources.isEmpty {
                        Section {
                            guide
                        } header: {
                            Text("How to Set Up Your Folder").foregroundStyle(.secondaryText)
                        }
                    }
                    BookSourcesSection(sources: sources, state: linking)
                    if !sources.isEmpty {
                        Section {
                            DisclosureGroup("How to Set Up Your Folder", isExpanded: $showsGuide) { guide }
                        }
                    }
                }
            }
        }
        .themedScreen()
        .linksSources(linking)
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

    @ViewBuilder
    private var guide: some View {
        Text(ComicFolderExample.instructions)
            .fixedSize(horizontal: false, vertical: true)
        ComicFolderExample()
    }
}
