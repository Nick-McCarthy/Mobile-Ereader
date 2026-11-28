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
        // A scroll view of its own rather than `ContentUnavailableView`, which can't scroll: with the buttons it
        // grows taller than the screen at large Dynamic Type sizes, and the audit reports all of it.
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "books.vertical")
                    .font(.largeTitle)
                    .imageScale(.large)
                    .foregroundStyle(.secondaryText)
                    .accessibilityHidden(true)
                Text("No Books Yet")
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                Text("Import EPUB files, or connect a folder of books so they stay in sync.")
                    .foregroundStyle(.secondaryText)
                VStack(spacing: 12) {
                    if BookSources.isAvailable(.iCloud) {
                        Button("Connect iCloud Drive") { pickingFolder = true }
                            .accessibilityHint("Choose a folder of books to link")
                    }
                    Button("Import a File") { importBooks() }
                        .accessibilityHint("Choose EPUB files to add")
                }
                .padding(.top, 8)
                // Large bordered buttons: plain text buttons are under the audit's minimum hit area.
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 32)
            .padding(.vertical, 48)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center)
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
