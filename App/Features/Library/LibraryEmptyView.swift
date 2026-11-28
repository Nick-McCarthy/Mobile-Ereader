import Core
import LibraryServices
import SwiftUI
import UniformTypeIdentifiers

/// The library with no books (P3.7): how to add some, with *Connect iCloud Drive* (which links a folder, as
/// Settings does) and *Import a File*. Dropbox and OneDrive get their own buttons once this version can read
/// them (`BookSources.isAvailable`). See docs/UI_SPEC.md#library.
struct LibraryEmptyView: View {
    /// Opens the library's EPUB picker.
    let importBooks: () -> Void
    @Environment(\.appEnvironment) private var environment
    @Environment(SyncCoordinator.self) private var sync
    @State private var pickingFolder = false
    @State private var errorMessage: String?

    var body: some View {
        // Not in `ScrollableUnavailableView`: when its `ViewThatFits` swaps views at larger sizes, the audit reports
        // every element as not supporting Dynamic Type. With no search bar above it, it has the room it needs.
        ContentUnavailableView {
            Label("No Books Yet", systemImage: "books.vertical")
        } description: {
            Text("Import EPUB files, or connect a folder of books so they stay in sync.")
                .foregroundStyle(.secondaryText)
        } actions: {
            if BookSources.isAvailable(.iCloud) {
                Button("Connect iCloud Drive") { pickingFolder = true }
                    .accessibilityHint("Choose a folder of books to link")
            }
            Button("Import a File") { importBooks() }
                .accessibilityHint("Choose EPUB files to add")
        }
        // Large bordered buttons: plain text buttons are under the audit's minimum hit area.
        .buttonStyle(.bordered)
        .controlSize(.large)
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
