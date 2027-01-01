import Core
import Foundation
import Persistence
import RemoteSources

/// The app's registrations with Dropbox and Microsoft: public identifiers, not secrets. A service whose
/// identifier is missing (an empty build setting) can't be linked. See docs/REMOTE_SOURCES.md.
public struct OAuthApps: Sendable {
    public var dropboxAppKey: String?
    public var microsoftClientId: String?
    /// For OneDrive's redirect, `msauth.<bundle id>://auth`.
    public var bundleIdentifier: String

    public init(dropboxAppKey: String?, microsoftClientId: String?, bundleIdentifier: String) {
        self.dropboxAppKey = dropboxAppKey.flatMap { $0.isEmpty ? nil : $0 }
        self.microsoftClientId = microsoftClientId.flatMap { $0.isEmpty ? nil : $0 }
        self.bundleIdentifier = bundleIdentifier
    }

    /// No registrations: only iCloud Drive / Files can be linked.
    public static let none = OAuthApps(dropboxAppKey: nil, microsoftClientId: nil, bundleIdentifier: "")
}

/// A Dropbox or OneDrive sign-in in progress: the adapter, signed in under the id the new source will have, until
/// a folder is chosen (`finishLinking`) or the user backs out (`cancelLinking`).
public struct PendingLink: Identifiable, Sendable {
    public let sourceId: LibrarySource.ID
    public let kind: SourceKind
    public let account: LinkedAccount
    public let remote: any RemoteSource

    public var id: LibrarySource.ID { sourceId }
}

/// The linked sources of books, or of comics (`content`), and their adapters, for Settings and sync (action plan P2.8,
/// P2.5, P2.6). Each content has its own folders and its own sign-ins, so one can be unlinked without the other.
public struct BookSources: Sendable {
    let sources: any LibrarySourceRepository
    let content: LibraryContent
    let apps: OAuthApps
    let tokenStores: [SourceKind: any TokenStore]
    let http: any HTTPClient
    /// Shows the provider's sign-in page; nil where sign-in isn't possible (tests that don't sign in).
    let authenticator: (any WebAuthenticator)?

    public init(
        sources: any LibrarySourceRepository,
        content: LibraryContent = .books,
        apps: OAuthApps = .none,
        tokenStores: [SourceKind: any TokenStore] = [:],
        http: any HTTPClient = URLSession.ephemeralClient,
        authenticator: (any WebAuthenticator)? = nil
    ) {
        self.sources = sources
        self.content = content
        self.apps = apps
        self.tokenStores = tokenStores
        self.http = http
        self.authenticator = authenticator
    }

    /// Whether this build can link and read the service: iCloud always; Dropbox and OneDrive when the app's
    /// registration with them is configured and there's somewhere to keep the tokens.
    public func isAvailable(_ kind: SourceKind) -> Bool {
        switch kind {
        case .iCloud: true
        case .dropbox: apps.dropboxAppKey != nil && tokenStores[.dropbox] != nil
        case .oneDrive: apps.microsoftClientId != nil && tokenStores[.oneDrive] != nil
        case .local: false
        }
    }

    /// The services the user can link, in the order Settings lists them.
    public static let linkableKinds: [SourceKind] = [.iCloud, .dropbox, .oneDrive]

    /// Every linked source, in Settings order.
    public func linkedSources() async throws -> [LibrarySource] {
        var linked: [LibrarySource] = []
        for kind in Self.linkableKinds {
            if let source = try await sources.source(kind: kind) { linked.append(source) }
        }
        return linked
    }

    /// The adapter that reads `source`, or nil if this build can't read that service.
    public func remote(for source: LibrarySource) -> (any RemoteSource)? {
        switch source.kind {
        case .iCloud: FilesRemoteSource(bookmark: source.rootBookmark, content: content)
        case .dropbox, .oneDrive: signInRemote(kind: source.kind, sourceId: source.id)
        case .local: nil
        }
    }

    /// The Dropbox or OneDrive adapter whose tokens are kept under `sourceId`.
    private func signInRemote(kind: SourceKind, sourceId: LibrarySource.ID) -> (any RemoteSource)? {
        guard let store = tokenStores[kind] else { return nil }
        switch kind {
        case .dropbox:
            guard let appKey = apps.dropboxAppKey else { return nil }
            return DropboxRemoteSource(
                appKey: appKey,
                sourceId: sourceId,
                store: store,
                http: http,
                authenticator: authenticator,
                content: content
            )
        case .oneDrive:
            guard let clientId = apps.microsoftClientId else { return nil }
            return OneDriveRemoteSource(
                clientId: clientId,
                bundleIdentifier: apps.bundleIdentifier,
                sourceId: sourceId,
                store: store,
                http: http,
                authenticator: authenticator,
                content: content
            )
        case .iCloud, .local:
            return nil
        }
    }

    // MARK: Dropbox and OneDrive

    /// Signs in to Dropbox or OneDrive, keeping the tokens under the id the new source will have. Next, the user
    /// picks a folder with the pending link's adapter. Throws `RemoteSourceError.cancelled` if they close the
    /// sign-in page, and `RepositoryError.sourceAlreadyLinked` if the service is linked already.
    public func signIn(to kind: SourceKind) async throws -> PendingLink {
        if try await sources.source(kind: kind) != nil { throw RepositoryError.sourceAlreadyLinked }
        let sourceId = UUID().uuidString
        guard let remote = signInRemote(kind: kind, sourceId: sourceId) else { throw RemoteSourceError.cancelled }
        let account = try await remote.link()
        return PendingLink(sourceId: sourceId, kind: kind, account: account, remote: remote)
    }

    /// Saves the signed-in service with the folder the user chose (`RemoteFolder.root` for the whole drive).
    @discardableResult
    public func finishLinking(_ pending: PendingLink, folder: RemoteFolder) async throws -> LibrarySource {
        let source = LibrarySource(
            id: pending.sourceId,
            kind: pending.kind,
            accountLabel: pending.account.label,
            rootId: folder.id,
            rootDisplayPath: folder.displayPath
        )
        do {
            try await sources.addSource(source)
        } catch {
            await cancelLinking(pending)
            throw error
        }
        return source
    }

    /// The user backed out before choosing a folder: signs out, so no tokens are left without a source.
    public func cancelLinking(_ pending: PendingLink) async {
        try? await pending.remote.unlink()
    }

    /// Signs in to a linked Dropbox or OneDrive again after it lost access (`needsRelink`), keeping its folder.
    /// The new tokens replace the old ones, and the next sync puts the source's status back to OK.
    public func signInAgain(_ source: LibrarySource) async throws {
        guard let remote = remote(for: source) else { throw RemoteSourceError.cancelled }
        _ = try await remote.link()
    }

    /// Points a linked Dropbox or OneDrive at another folder. The next sync is a full listing; books not in the
    /// new folder are flagged missing.
    public func changeFolder(of sourceId: LibrarySource.ID, to folder: RemoteFolder) async throws {
        try await sources.changeRoot(
            id: sourceId,
            rootId: folder.id,
            rootBookmark: nil,
            rootDisplayPath: folder.displayPath
        )
    }

    /// What `SyncEngine` needs for each source this version can read.
    public func syncTargets(for linked: [LibrarySource]) -> [SyncTarget] {
        linked.compactMap { source in remote(for: source).map { SyncTarget(source: source, remote: $0) } }
    }

    /// Links the iCloud Drive / Files folder the user picked (a security-scoped URL from the folder picker).
    /// The folder's name is shown as the account; the folder is the whole root. Throws
    /// `RepositoryError.sourceAlreadyLinked` if a folder is linked already.
    @discardableResult
    @concurrent
    public func linkFolder(at url: URL) async throws -> LibrarySource {
        let remote = FilesRemoteSource(bookmark: nil)
        try await remote.link(folderAt: url)
        let name = url.lastPathComponent
        let source = LibrarySource(
            kind: .iCloud,
            accountLabel: name,
            rootId: "",
            rootBookmark: await remote.bookmark,
            rootDisplayPath: "/\(name)"
        )
        try await sources.addSource(source)
        return source
    }

    /// Points the linked iCloud source at another folder, or the same one again when access was lost
    /// (`needsRelink`). The next sync is a full listing; books not in the new folder are flagged missing.
    @concurrent
    public func changeFolder(of sourceId: LibrarySource.ID, to url: URL) async throws {
        let remote = FilesRemoteSource(bookmark: nil)
        try await remote.link(folderAt: url)
        try await sources.changeRoot(
            id: sourceId,
            rootId: "",
            rootBookmark: await remote.bookmark,
            rootDisplayPath: "/\(url.lastPathComponent)"
        )
    }

    /// After a sync: saves the bookmark an iCloud adapter re-created because the old one was stale.
    public func saveRefreshedBookmarks(_ targets: [SyncTarget]) async {
        for target in targets {
            guard let files = target.remote as? FilesRemoteSource else { continue }
            let bookmark = await files.bookmark
            if let bookmark, bookmark != target.source.rootBookmark {
                try? await sources.saveRootBookmark(id: target.source.id, bookmark: bookmark)
            }
        }
    }
}
