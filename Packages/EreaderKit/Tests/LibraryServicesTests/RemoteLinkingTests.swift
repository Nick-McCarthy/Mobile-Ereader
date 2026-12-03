import Core
import Foundation
import Persistence
import RemoteSources
import RemoteSourcesTesting
import Testing

@testable import LibraryServices

/// No network: every request fails as if offline (so a revoke on sign-out fails, and is ignored).
private struct OfflineHTTP: HTTPClient {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        throw URLError(.notConnectedToInternet)
    }
}

private let apps = OAuthApps(dropboxAppKey: "test-app-key", microsoftClientId: "test-client-id", bundleIdentifier: "b")

@Suite("Linking Dropbox and OneDrive")
struct RemoteLinkingTests {
    let repositories: DatabaseRepositories
    let dropboxStore = InMemoryTokenStore()
    let oneDriveStore = InMemoryTokenStore()
    let bookSources: BookSources

    init() throws {
        repositories = DatabaseRepositories(database: try AppDatabase.inMemory())
        bookSources = BookSources(
            sources: repositories.sources,
            apps: apps,
            tokenStores: [.dropbox: dropboxStore, .oneDrive: oneDriveStore],
            http: OfflineHTTP()
        )
    }

    private func pendingDropbox(id: String = "new-source") throws -> PendingLink {
        try dropboxStore.save(
            OAuthTokens(accessToken: "access-1", refreshToken: "refresh-1", expiresAt: nil),
            forSource: id
        )
        let remote = DropboxRemoteSource(appKey: "test-app-key", sourceId: id, store: dropboxStore, http: OfflineHTTP())
        return PendingLink(
            sourceId: id,
            kind: .dropbox,
            account: LinkedAccount(label: "reader@example.com"),
            remote: remote
        )
    }

    @Test("Dropbox and OneDrive need the app's registration and somewhere to keep tokens")
    func availability() {
        let plain = BookSources(sources: repositories.sources)
        #expect(plain.isAvailable(.iCloud))
        #expect(!plain.isAvailable(.dropbox))
        #expect(!plain.isAvailable(.oneDrive))
        #expect(!plain.isAvailable(.local))

        #expect(bookSources.isAvailable(.dropbox))
        #expect(bookSources.isAvailable(.oneDrive))

        let emptyKey = OAuthApps(dropboxAppKey: "", microsoftClientId: "id", bundleIdentifier: "b")
        let partial = BookSources(sources: repositories.sources, apps: emptyKey, tokenStores: [.dropbox: dropboxStore])
        #expect(!partial.isAvailable(.dropbox), "an empty build setting is no key")
        #expect(!partial.isAvailable(.oneDrive), "no token store")
    }

    @Test("Linked Dropbox and OneDrive sources get their adapters, and are synced")
    func adapters() {
        let dropbox = LibrarySource(kind: .dropbox, rootId: "id:books", rootDisplayPath: "/Books")
        let oneDrive = LibrarySource(kind: .oneDrive, rootId: "", rootDisplayPath: "/")
        #expect(bookSources.remote(for: dropbox)?.kind == .dropbox)
        #expect(bookSources.remote(for: oneDrive)?.kind == .oneDrive)
        #expect(bookSources.syncTargets(for: [dropbox, oneDrive]).count == 2)
        #expect(BookSources(sources: repositories.sources).remote(for: dropbox) == nil)
    }

    @Test("Signing in to a service that's linked already is refused")
    func alreadyLinked() async throws {
        try await repositories.sources.addSource(LibrarySource(kind: .dropbox))
        await #expect(throws: RepositoryError.sourceAlreadyLinked) { try await bookSources.signIn(to: .dropbox) }
    }

    @Test("Signing in without a sign-in page is cancelled, and nothing is saved")
    func noSignInPage() async throws {
        await #expect(throws: RemoteSourceError.cancelled) { try await bookSources.signIn(to: .oneDrive) }
        #expect(try await repositories.sources.source(kind: .oneDrive) == nil)
        #expect(try oneDriveStore.storedSourceIds().isEmpty)
    }

    @Test("Choosing a folder saves the source under the id its tokens are kept by")
    func finishLinking() async throws {
        let pending = try pendingDropbox()
        let folder = RemoteFolder(id: "id:books", name: "Books", displayPath: "/Books")

        let source = try await bookSources.finishLinking(pending, folder: folder)

        let saved = try #require(try await repositories.sources.source(kind: .dropbox))
        #expect(saved == source)
        #expect(saved.id == "new-source")
        #expect(saved.accountLabel == "reader@example.com")
        #expect(saved.rootId == "id:books")
        #expect(saved.rootDisplayPath == "/Books")
        #expect(saved.rootBookmark == nil)
        #expect(try dropboxStore.tokens(forSource: "new-source") != nil)
    }

    @Test("Choosing the whole drive saves an empty folder id")
    func wholeDrive() async throws {
        let source = try await bookSources.finishLinking(try pendingDropbox(), folder: .root)
        #expect(source.rootId == "")
        #expect(source.rootDisplayPath == "/")
    }

    @Test("Backing out of the folder browser signs out, leaving no tokens")
    func cancelLinking() async throws {
        let pending = try pendingDropbox()

        await bookSources.cancelLinking(pending)

        #expect(try dropboxStore.tokens(forSource: "new-source") == nil)
        #expect(try await repositories.sources.source(kind: .dropbox) == nil)
    }

    @Test("A link that can't be saved signs out again")
    func finishFails() async throws {
        try await repositories.sources.addSource(LibrarySource(kind: .dropbox))
        let pending = try pendingDropbox()

        await #expect(throws: RepositoryError.sourceAlreadyLinked) {
            try await bookSources.finishLinking(pending, folder: .root)
        }
        #expect(try dropboxStore.tokens(forSource: "new-source") == nil)
    }

    @Test("Changing a Dropbox or OneDrive folder saves it and clears the cursor")
    func changeFolder() async throws {
        let source = LibrarySource(kind: .oneDrive, rootId: "", rootDisplayPath: "/")
        try await repositories.sources.addSource(source)
        try await repositories.sources.recordSyncSuccess(id: source.id, cursor: "walk:1", at: Date())

        let folder = RemoteFolder(id: "item-books", name: "Books", displayPath: "/Books")
        try await bookSources.changeFolder(of: source.id, to: folder)

        let saved = try #require(try await repositories.sources.source(kind: .oneDrive))
        #expect(saved.rootId == "item-books")
        #expect(saved.rootDisplayPath == "/Books")
        #expect(saved.syncCursor == nil)
    }
}
