import Core
import RemoteSources
import SwiftUI

/// Choosing the Dropbox or OneDrive folder to sync: one screen per folder, so the back button and each screen's
/// path work as breadcrumbs; *Use This Folder* inside a folder, *Use Whole Dropbox* (or OneDrive) at the top.
/// See docs/UI_SPEC.md#settings.
struct RemoteFolderBrowser: View {
    let kind: SourceKind
    let remote: any RemoteSource
    let onChoose: (RemoteFolder) -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            RemoteFolderList(folder: nil, kind: kind, remote: remote, onChoose: onChoose)
                .navigationDestination(for: RemoteFolder.self) { folder in
                    RemoteFolderList(folder: folder, kind: kind, remote: remote, onChoose: onChoose)
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", action: onCancel)
                    }
                }
        }
        // Only Cancel or a choice closes it, so a half-finished link is always either saved or signed out.
        .interactiveDismissDisabled()
    }
}

/// The folders inside one folder (`nil` is the top of the drive).
private struct RemoteFolderList: View {
    let folder: RemoteFolder?
    let kind: SourceKind
    let remote: any RemoteSource
    let onChoose: (RemoteFolder) -> Void
    @Environment(\.libraryContent) private var content
    @State private var state = LoadState.loading

    enum LoadState {
        case loading
        case loaded([RemoteFolder])
        case failed(String)
    }

    var body: some View {
        List {
            ThemedRows {
                Section {
                    if let folder {
                        Button("Use This Folder") { onChoose(folder) }
                    } else {
                        Button("Use Whole \(kind.serviceName)") { onChoose(.root) }
                    }
                } header: {
                    Text(kind.folderLabel(folder?.displayPath ?? "/")).foregroundStyle(.secondaryText)
                }
                Section {
                    folders
                } header: {
                    Text("Folders").foregroundStyle(.secondaryText)
                }
                Text(explanation)
                    .font(.footnote)
                    .foregroundStyle(.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .themedScreen()
        .navigationTitle(folder?.name ?? kind.serviceName)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private var explanation: LocalizedStringKey {
        switch content {
        case .books: "Books in the folder you choose, and in every folder inside it, are added to your library."
        case .comics: "Choose the folder that holds your comics: a folder for each comic, with a CBZ file per chapter."
        }
    }

    @ViewBuilder
    private var folders: some View {
        switch state {
        case .loading:
            HStack(spacing: 12) {
                ProgressView()
                Text("Loading folders…").foregroundStyle(.secondaryText)
            }
            .accessibilityElement(children: .combine)
        case .loaded(let folders) where folders.isEmpty:
            Text("No folders inside").foregroundStyle(.secondaryText)
        case .loaded(let folders):
            ForEach(folders, id: \.id) { child in
                NavigationLink(value: child) {
                    Label(child.name, systemImage: "folder")
                }
            }
        case .failed(let message):
            Text(message).foregroundStyle(.secondaryText)
            Button("Try Again") {
                Task { await load() }
            }
        }
    }

    private func load() async {
        state = .loading
        do {
            state = .loaded(try await remote.listFolders(in: folder))
        } catch is CancellationError {
            // The screen closed; nothing to show.
        } catch RemoteSourceError.needsRelink {
            state = .failed(String(localized: "The app lost access to \(kind.serviceName). Sign in again."))
        } catch {
            state = .failed(String(localized: "The folders couldn't be loaded. Check your connection and try again."))
        }
    }
}
