import Core
import LibraryServices
import Persistence
import RemoteSources
import SwiftUI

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
    /// The screen's, which shows its sheets (`View.linksSources`).
    let state: SourceLinking
    @Environment(\.appEnvironment) private var environment
    @Environment(\.libraryContent) private var content
    @Environment(SyncCoordinator.self) private var sync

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
                    state.pickingFolder = true
                } else if let linking {
                    Task { await state.signIn(to: kind, with: linking) }
                }
            } label: {
                SourceRow(
                    kind: kind,
                    source: nil,
                    progress: nil,
                    signingIn: state.signingIn == kind,
                    linkingNote: state.note(for: kind)
                )
            }
            .disabled(state.signingIn != nil)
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
    /// How far linking got, when it was left unfinished.
    var linkingNote: String?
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
        guard let source else { return linkingNote ?? String(localized: "Not linked") }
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
