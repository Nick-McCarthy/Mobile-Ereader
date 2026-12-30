import Core
import LibraryServices
import Persistence
import RemoteSources
import SwiftUI
import UniformTypeIdentifiers

/// How Settings and the library name each service.
extension SourceKind {
    var displayName: LocalizedStringKey {
        switch self {
        case .iCloud: "iCloud Drive / Files"
        case .dropbox: "Dropbox"
        case .oneDrive: "OneDrive"
        case .local: "On This iPhone"
        }
    }

    /// The name inside a sentence, such as "Your files in iCloud Drive won't be changed."
    var serviceName: String {
        switch self {
        case .iCloud: String(localized: "iCloud Drive")
        case .dropbox: String(localized: "Dropbox")
        case .oneDrive: String(localized: "OneDrive")
        case .local: String(localized: "this iPhone")
        }
    }

    var systemImage: String {
        switch self {
        case .iCloud: "icloud"
        case .dropbox: "shippingbox"
        case .oneDrive: "cloud"
        case .local: "iphone"
        }
    }

    /// A linked folder's path as Settings shows it: "Whole OneDrive" for the top of the drive, otherwise the path.
    func folderLabel(_ displayPath: String) -> String {
        displayPath.isEmpty || displayPath == "/" ? String(localized: "Whole \(serviceName)") : displayPath
    }
}

extension LibrarySource {
    /// The linked folder as Settings shows it, such as "Whole Dropbox" or "/Books".
    var folderLabel: String { kind.folderLabel(rootDisplayPath) }
}

/// Settings › Book Sources, and Comic Sources on a screen of their own (`libraryContent`): one row per service, *Sync
/// Now*, and the read-only promise. See docs/UI_SPEC.md#settings.
struct BookSourcesSection: View {
    let sources: [LibrarySource]
    @Environment(\.appEnvironment) private var environment
    @Environment(\.libraryContent) private var content
    @Environment(SyncCoordinator.self) private var sync
    @State private var pickingFolder = false
    /// Dropbox or OneDrive while its sign-in page is up.
    @State private var signingIn: SourceKind?
    /// Signed in to Dropbox or OneDrive; choosing the folder.
    @State private var pendingLink: PendingLink?
    @State private var errorMessage: String?

    private var linking: BookSources? { environment?.sources(for: content).linking }

    private var linkHint: LocalizedStringKey {
        content == .comics ? "Choose a folder of comics to link" : "Choose a folder of books to link"
    }

    private var signInHint: LocalizedStringKey {
        content == .comics ? "Sign in, then choose a folder of comics" : "Sign in, then choose a folder of books"
    }

    var body: some View {
        Section {
            ForEach(BookSources.linkableKinds, id: \.self) { kind in
                row(for: kind)
            }
            syncButton
            // A row rather than the section footer: the audit reports footers as not fully scaling with
            // Dynamic Type.
            Text("App Access is Read-Only")
                .font(.footnote)
                .foregroundStyle(.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        } header: {
            Text(content == .comics ? "Comic Sources" : "Book Sources").foregroundStyle(.secondaryText)
        }
        .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { result in
            guard case .success(let url) = result else { return }
            Task { await link(url) }
        }
        .sheet(item: $pendingLink) { pending in
            RemoteFolderBrowser(
                kind: pending.kind,
                remote: pending.remote,
                onChoose: { folder in finishLinking(pending, folder: folder) },
                onCancel: { cancelLinking(pending) }
            )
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

    @ViewBuilder
    private func row(for kind: SourceKind) -> some View {
        if let source = sources.first(where: { $0.kind == kind }) {
            NavigationLink(value: SourceRoute(id: source.id, content: content)) {
                SourceRow(kind: kind, source: source, progress: sync.progress[source.id])
            }
        } else if linking?.isAvailable(kind) == true {
            Button {
                if kind == .iCloud {
                    pickingFolder = true
                } else {
                    Task { await signIn(to: kind) }
                }
            } label: {
                SourceRow(kind: kind, source: nil, progress: nil, signingIn: signingIn == kind)
            }
            .disabled(signingIn != nil)
            .accessibilityHint(kind == .iCloud ? linkHint : signInHint)
        } else {
            SourceRow(kind: kind, source: nil, progress: nil, available: false)
        }
    }

    @ViewBuilder
    private var syncButton: some View {
        if sync.isSyncing {
            Button("Cancel Sync", role: .destructive) { sync.cancel() }
                .foregroundStyle(.accessibleDestructive)
        } else if sources.contains(where: { linking?.isAvailable($0.kind) == true }) {
            // Hidden rather than disabled when nothing is linked: a disabled button's text fails the contrast audit.
            Button("Sync Now") {
                Task { await sync.sync() }
            }
        }
    }

    private func link(_ url: URL) async {
        errorMessage = await FolderLinking.link(url, content: content, environment: environment, sync: sync)
    }

    /// Shows the service's sign-in page; once signed in, the folder browser.
    private func signIn(to kind: SourceKind) async {
        guard let linking else { return }
        signingIn = kind
        defer { signingIn = nil }
        do {
            pendingLink = try await linking.signIn(to: kind)
        } catch RemoteSourceError.cancelled {
            // The user closed the sign-in page.
        } catch {
            errorMessage = String(
                localized: "Couldn't sign in to \(kind.serviceName). Check your connection and try again."
            )
        }
    }

    private func finishLinking(_ pending: PendingLink, folder: RemoteFolder) {
        pendingLink = nil
        guard let linking else { return }
        Task {
            do {
                let source = try await linking.finishLinking(pending, folder: folder)
                await sync.sync(only: source.id)
            } catch {
                errorMessage = String(localized: "\(pending.kind.serviceName) couldn't be linked. Try again.")
            }
        }
    }

    /// Backing out of the folder browser signs out again, so no tokens are left without a source.
    private func cancelLinking(_ pending: PendingLink) {
        pendingLink = nil
        guard let linking else { return }
        Task { await linking.cancelLinking(pending) }
    }
}

/// Opens a linked source's detail screen.
struct SourceRoute: Hashable {
    var id: LibrarySource.ID
    var content: LibraryContent
}

/// A service in Settings: its name, and what's linked (folder, last sync, problems) or its sync progress.
struct SourceRow: View {
    let kind: SourceKind
    let source: LibrarySource?
    let progress: SyncProgress?
    var available = true
    var signingIn = false
    @Environment(\.libraryContent) private var content

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: kind.systemImage)
                .frame(width: 28)
                .foregroundStyle(available ? AnyShapeStyle(.accessibleAccent) : AnyShapeStyle(.secondaryText))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.displayName)
                    .foregroundStyle(available ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondaryText))
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondaryText)
            }
            Spacer(minLength: 0)
            if signingIn {
                ProgressView()
                    .accessibilityLabel("Signing In")
            }
            if source?.status == .needsRelink || source?.status == .error {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .accessibilityLabel("Needs Attention")
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        guard available else { return String(localized: "Not available in this build") }
        guard let source else { return String(localized: "Not linked") }
        if let progress, let text = SyncStatusText.running(progress, content: content) { return text }
        switch source.status {
        case .needsRelink:
            if kind == .iCloud { return String(localized: "Choose the folder again to keep syncing") }
            return String(localized: "Sign in again to keep syncing")
        case .error: return source.lastSyncError ?? String(localized: "The last sync didn't finish")
        case .ok: break
        }
        guard let synced = source.lastSyncedAt else {
            return String(localized: "\(source.folderLabel) · Not synced yet")
        }
        let when = synced.formatted(.relative(presentation: .named))
        return String(localized: "\(source.folderLabel) · Synced \(when)")
    }
}

/// Words for a sync in progress, shared by Settings and the sync banner.
enum SyncStatusText {
    /// "Looking for books…" or "Reading 12 of 40" (books, or comics' covers), or nil once the sync has finished.
    static func running(_ progress: SyncProgress, content: LibraryContent) -> String? {
        switch progress.phase {
        case .listing:
            return content == .comics
                ? String(localized: "Looking for comics…") : String(localized: "Looking for books…")
        case .fetchingMetadata:
            return content == .comics
                ? String(localized: "Reading covers, \(progress.processed) of \(progress.toProcess)")
                : String(localized: "Reading \(progress.processed) of \(progress.toProcess)")
        case .finished:
            return nil
        }
    }
}
