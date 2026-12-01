import Core
import LibraryServices
import SwiftUI
import UniformTypeIdentifiers

/// The library with no books (P3.7): how to add some, with *Connect iCloud Drive* (which links a folder, as
/// Settings does) and *Import a File*. Dropbox and OneDrive are linked in Settings, where signing in and
/// choosing a folder have room. See docs/UI_SPEC.md#library.
struct LibraryEmptyView: View {
    /// Opens the library's EPUB picker.
    let importBooks: () -> Void
    @Environment(\.appEnvironment) private var environment
    @Environment(SyncCoordinator.self) private var sync
    @State private var pickingFolder = false
    @State private var errorMessage: String?

    var body: some View {
        EmptyStateView(
            "No Books Yet",
            systemImage: "books.vertical",
            description: "Import EPUB files, or connect a folder of books so they stay in sync."
        ) {
            if environment?.bookSources.isAvailable(.iCloud) ?? true {
                Button("Connect iCloud Drive") { pickingFolder = true }
                    .accessibilityHint("Choose a folder of books to link")
            }
            Button("Import a File") { importBooks() }
                .accessibilityHint("Choose EPUB files to add")
        }
        .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { result in
            guard case .success(let url) = result else { return }
            Task { errorMessage = await FolderLinking.link(url, environment: environment, sync: sync) }
        }
        .alert(
            "Couldn't Link Folder",
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }
}
