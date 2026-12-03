import Core
import LibraryServices
import Persistence
import RemoteSources
import SwiftUI
import UniformTypeIdentifiers

/// A linked source: its folder and sync state, *Sync This Source*, *Change Folder*, *Sign In Again* (Dropbox and
/// OneDrive, after they lost access), and *Unlink* with a confirmation that states the outcome.
/// See docs/UI_SPEC.md#settings and docs/REMOTE_SOURCES.md.
struct SourceDetailView: View {
    let sourceId: LibrarySource.ID
    @Environment(\.appEnvironment) private var environment
    @Environment(SyncCoordinator.self) private var sync
    @Environment(\.dismiss) private var dismiss
    @State private var source: LibrarySource?
    @State private var pickingFolder = false
    /// The Dropbox or OneDrive folder browser, for *Change Folder*.
    @State private var browsingFolders = false
    @State private var signingIn = false
    @State private var unlinkPreview: UnlinkPreview?
    @State private var errorMessage: String?

    var body: some View {
        Form {
            ThemedRows {
                if let source {
                    details(source)
                    actions(source)
                }
            }
        }
        .themedScreen()
        .navigationTitle(source?.kind.displayName ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { result in
            guard case .success(let url) = result else { return }
            Task { await changeFolder(to: url) }
        }
        .sheet(isPresented: $browsingFolders) {
            if let source, let remote = environment?.bookSources.remote(for: source) {
                RemoteFolderBrowser(
                    kind: source.kind,
                    remote: remote,
                    onChoose: { folder in
                        browsingFolders = false
                        Task { await changeFolder(to: folder) }
                    },
                    onCancel: { browsingFolders = false }
                )
            }
        }
        .confirmationDialog(
            "Unlink \(source?.kind.serviceName ?? "")?",
            isPresented: Binding(get: { unlinkPreview != nil }, set: { if !$0 { unlinkPreview = nil } }),
            titleVisibility: .visible,
            presenting: unlinkPreview
        ) { _ in
            Button("Unlink", role: .destructive) {
                Task { await unlink() }
            }
            Button("Cancel", role: .cancel) {}
        } message: { preview in
            Text(
                """
                ^[\(preview.notDownloaded) book](inflect: true) not downloaded will be removed from your library. \
                ^[\(preview.downloaded) downloaded book](inflect: true) will stay. \
                Your files in \(source?.kind.serviceName ?? "") won't be changed.
                """
            )
        }
        .alert(
            "Something Went Wrong",
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .task {
            guard let environment else { return }
            do {
                for try await sources in environment.repositories.sources.observeSources() {
                    source = sources.first { $0.id == sourceId }
                    if source == nil { dismiss() }
                }
            } catch {
                source = nil
            }
        }
    }

    @ViewBuilder
    private func details(_ source: LibrarySource) -> some View {
        Section {
            InfoRow(label: "Folder", value: source.rootDisplayPath)
            if let progress = sync.progress[source.id], let running = SyncStatusText.running(progress) {
                InfoRow(label: "Sync", value: running)
            } else if let synced = source.lastSyncedAt {
                InfoRow(label: "Last Synced", value: synced.formatted(.relative(presentation: .named)))
            } else {
                InfoRow(label: "Last Synced", value: String(localized: "Not yet"))
            }
            if let progress = sync.progress[source.id], case .finished = progress.phase {
                InfoRow(label: "Books Found", value: progress.found.formatted())
                if progress.errors > 0 {
                    InfoRow(label: "Couldn't Read", value: progress.errors.formatted())
                }
            }
        } footer: {
            switch source.status {
            case .needsRelink where source.kind == .iCloud:
                Text("The app lost access to this folder. Choose it again to keep syncing.")
                    .foregroundStyle(.secondaryText)
            case .needsRelink:
                Text("The app lost access to \(source.kind.serviceName). Sign in again to keep syncing.")
                    .foregroundStyle(.secondaryText)
            case .error:
                Text(source.lastSyncError ?? String(localized: "The last sync didn't finish."))
                    .foregroundStyle(.secondaryText)
            case .ok:
                EmptyView()
            }
        }
    }

    @ViewBuilder
    private func actions(_ source: LibrarySource) -> some View {
        Section {
            if sync.isSyncing {
                Button("Cancel Sync", role: .destructive) { sync.cancel() }
                    .foregroundStyle(.accessibleDestructive)
            } else {
                // Text-only buttons: with an icon, Form keeps the label on one line, which the audit reports as
                // clipped at large Dynamic Type sizes.
                Button("Sync This Source") {
                    Task { await sync.sync(only: source.id) }
                }
            }
            if source.kind == .iCloud {
                Button(
                    source.status == .needsRelink ? LocalizedStringKey("Choose Folder Again…") : "Change Folder…"
                ) {
                    pickingFolder = true
                }
                .disabled(sync.isSyncing)
            } else {
                if source.status == .needsRelink {
                    Button("Sign In Again…") {
                        Task { await signInAgain(source) }
                    }
                    .disabled(sync.isSyncing || signingIn)
                }
                Button("Change Folder…") {
                    browsingFolders = true
                }
                .disabled(sync.isSyncing || signingIn)
            }
        }
        Section {
            Button("Unlink…", role: .destructive) {
                Task { await prepareUnlink() }
            }
            .foregroundStyle(.accessibleDestructive)
            .disabled(sync.isSyncing)
        }
    }

    private func changeFolder(to url: URL) async {
        guard let environment else { return }
        do {
            try await environment.bookSources.changeFolder(of: sourceId, to: url)
            await sync.sync(only: sourceId)
        } catch {
            errorMessage = String(localized: "Choose a folder you can open in the Files app, then try again.")
        }
    }

    private func changeFolder(to folder: RemoteFolder) async {
        guard let environment else { return }
        do {
            try await environment.bookSources.changeFolder(of: sourceId, to: folder)
            await sync.sync(only: sourceId)
        } catch {
            errorMessage = String(localized: "The folder couldn't be changed. Try again.")
        }
    }

    /// Signs in to Dropbox or OneDrive again, keeping the folder, then syncs (which clears *Needs Attention*).
    private func signInAgain(_ source: LibrarySource) async {
        guard let environment else { return }
        signingIn = true
        defer { signingIn = false }
        do {
            try await environment.bookSources.signInAgain(source)
            await sync.sync(only: sourceId)
        } catch RemoteSourceError.cancelled {
            // The user closed the sign-in page.
        } catch {
            errorMessage = String(
                localized: "Couldn't sign in to \(source.kind.serviceName). Check your connection and try again."
            )
        }
    }

    private func prepareUnlink() async {
        guard let environment else { return }
        unlinkPreview = try? await environment.unlinker.preview(sourceId: sourceId)
    }

    private func unlink() async {
        guard let environment, let source else { return }
        do {
            let remote = environment.bookSources.remote(for: source)
            // The source list observed above then drops this source and closes the screen.
            try await environment.unlinker.unlink(sourceId: sourceId, remote: remote)
        } catch {
            errorMessage = String(localized: "The source couldn't be unlinked. Try again.")
        }
    }
}
