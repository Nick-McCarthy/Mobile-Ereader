import Core
import Foundation
import RemoteSourcesTesting
import Testing

@testable import RemoteSources

// Replies follow the shapes in Dropbox's HTTP API documentation, with made-up ids, names, and tokens.

private let tokenEndpoint = "https://api.dropboxapi.com/oauth2/token"
private let listFolder = "https://api.dropboxapi.com/2/files/list_folder"
private let listContinue = "https://api.dropboxapi.com/2/files/list_folder/continue"
private let currentAccount = "https://api.dropboxapi.com/2/users/get_current_account"
private let revoke = "https://api.dropboxapi.com/2/auth/token/revoke"
private let fileDownload = "https://content.dropboxapi.com/2/files/download"

/// Every endpoint the adapter may call. None of them changes anything in the user's Dropbox.
private let readOnlyEndpoints: Set<String> = [
    "POST api.dropboxapi.com/oauth2/token",
    "POST api.dropboxapi.com/2/files/list_folder",
    "POST api.dropboxapi.com/2/files/list_folder/continue",
    "POST api.dropboxapi.com/2/users/get_current_account",
    "POST api.dropboxapi.com/2/auth/token/revoke",
    "POST content.dropboxapi.com/2/files/download",
]

private let sourceId = "source-1"

/// A Dropbox source already signed in (tokens good for an hour) that talks only to `http`.
private func signedIn(
    _ http: ScriptedHTTP,
    store: InMemoryTokenStore = InMemoryTokenStore()
) throws -> DropboxRemoteSource {
    try store.save(freshTokens(), forSource: sourceId)
    return DropboxRemoteSource(appKey: "test-app-key", sourceId: sourceId, store: store, http: http)
}

private func fileEntry(_ name: String, id: String, path: String, hash: String = "hash-1") -> String {
    let fields = [
        #"".tag":"file""#,
        #""name":"\#(name)""#,
        #""id":"\#(id)""#,
        #""path_display":"\#(path)""#,
        #""path_lower":"\#(path.lowercased())""#,
        #""size":1000"#,
        #""rev":"015f1a2b3c4d""#,
        #""content_hash":"\#(hash)""#,
        #""server_modified":"2026-03-01T10:00:00Z""#,
    ]
    return "{\(fields.joined(separator: ","))}"
}

private func folderEntry(_ name: String, id: String, path: String) -> String {
    #"{".tag":"folder","name":"\#(name)","id":"\#(id)","path_display":"\#(path)","path_lower":"\#(path.lowercased())"}"#
}

private func deletedEntry(_ name: String, path: String) -> String {
    #"{".tag":"deleted","name":"\#(name)","path_display":"\#(path)","path_lower":"\#(path.lowercased())"}"#
}

private func page(_ entries: [String], cursor: String, hasMore: Bool = false) -> ScriptedHTTP.Reply {
    .json(#"{"entries":[\#(entries.joined(separator: ","))],"cursor":"\#(cursor)","has_more":\#(hasMore)}"#)
}

private func book(_ name: String, id: String, path: String, hash: String = "hash-1") -> RemoteFile {
    RemoteFile(
        remoteId: id,
        displayPath: path,
        name: name,
        size: 1000,
        version: hash,
        modifiedAt: ProviderDate.parse("2026-03-01T10:00:00Z")
    )
}

@Suite("Dropbox source")
struct DropboxRemoteSourceTests {
    // MARK: Linking

    @Test("link() signs in, saves the tokens, and labels the account with its email")
    func link() async throws {
        let http = ScriptedHTTP()
        await http.on("POST", tokenEndpoint, tokenReply(access: "access-1"))
        await http.on("POST", currentAccount, .json(#"{"email":"reader@example.com","name":{"display_name":"A"}}"#))
        let store = InMemoryTokenStore()
        let source = DropboxRemoteSource(
            appKey: "test-app-key",
            sourceId: sourceId,
            store: store,
            http: http,
            authenticator: ApprovingAuthenticator()
        )

        let account = try await source.link()

        #expect(account.label == "reader@example.com")
        #expect(try store.tokens(forSource: sourceId)?.accessToken == "access-1")
        let requests = await http.requests
        #expect(requests.count == 2)
        #expect(requests.last?.bearer == "Bearer access-1")
        #expect(requests.last?.httpBody == nil)
    }

    @Test("The sign-in asks for read-only scopes and a refresh token")
    func scopes() throws {
        let configuration = DropboxRemoteSource.oauthConfiguration(appKey: "test-app-key")
        #expect(configuration.scopes == ["account_info.read", "files.metadata.read", "files.content.read"])
        #expect(configuration.extraAuthorizeParameters["token_access_type"] == "offline")
        #expect(configuration.redirectURI.absoluteString == "db-test-app-key://2/token")
    }

    @Test("link() without a sign-in page is cancelled")
    func linkWithoutAuthenticator() async throws {
        let store = InMemoryTokenStore()
        let source = DropboxRemoteSource(appKey: "k", sourceId: sourceId, store: store, http: ScriptedHTTP())
        await #expect(throws: RemoteSourceError.cancelled) { try await source.link() }
    }

    @Test("unlink() revokes the token and deletes it")
    func unlink() async throws {
        let http = ScriptedHTTP()
        await http.on("POST", revoke, .json("null"))
        let store = InMemoryTokenStore()
        let source = try signedIn(http, store: store)

        try await source.unlink()

        #expect(try store.tokens(forSource: sourceId) == nil)
        let requests = await http.requests
        #expect(requests.map(\.url?.absoluteString) == [revoke])
        #expect(requests.first?.bearer == "Bearer access-1")
    }

    // MARK: Folders

    @Test("listFolders follows has_more and returns only folders, sorted by name")
    func listFolders() async throws {
        let http = ScriptedHTTP()
        await http.on(
            "POST",
            listFolder,
            page(
                [
                    folderEntry("Poetry", id: "id:poe", path: "/Books/Poetry"),
                    fileEntry("a.epub", id: "id:a", path: "/Books/a.epub"),
                ],
                cursor: "c1",
                hasMore: true
            )
        )
        let fiction = folderEntry("Fiction", id: "id:fic", path: "/Books/Fiction")
        await http.on("POST", listContinue, page([fiction], cursor: "c2"))
        let source = try signedIn(http)

        let books = RemoteFolder(id: "id:books", name: "Books", displayPath: "/Books")
        let folders = try await source.listFolders(in: books)

        #expect(
            folders == [
                RemoteFolder(id: "id:fic", name: "Fiction", displayPath: "/Books/Fiction"),
                RemoteFolder(id: "id:poe", name: "Poetry", displayPath: "/Books/Poetry"),
            ]
        )
        let requests = await http.requests
        #expect(requests[0].jsonBody["path"] as? String == "id:books")
        #expect(requests[0].jsonBody["recursive"] as? Bool == false)
        #expect(requests[1].jsonBody["cursor"] as? String == "c1")
    }

    @Test("listFolders(in: nil) lists the top of the Dropbox")
    func listTopFolders() async throws {
        let http = ScriptedHTTP()
        await http.on("POST", listFolder, page([folderEntry("Books", id: "id:books", path: "/Books")], cursor: "c1"))
        let source = try signedIn(http)

        let folders = try await source.listFolders(in: nil)

        #expect(folders.map(\.displayPath) == ["/Books"])
        #expect(await http.requests.first?.jsonBody["path"] as? String == "")
    }

    @Test("A folder that's gone is notFound")
    func folderNotFound() async throws {
        let http = ScriptedHTTP()
        let body = #"{"error_summary":"path/not_found/..","error":{".tag":"path","path":{".tag":"not_found"}}}"#
        await http.on("POST", listFolder, .json(body, status: 409))
        let source = try signedIn(http)

        await #expect(throws: RemoteSourceError.notFound) { try await source.listFolders(in: nil) }
    }

    // MARK: Listing books

    @Test("A first sync is a full, recursive listing of EPUBs across pages, then the cursor")
    func fullListing() async throws {
        let http = ScriptedHTTP()
        await http.on(
            "POST",
            listFolder,
            page(
                [
                    folderEntry("Fiction", id: "id:fic", path: "/Books/Fiction"),
                    fileEntry("a.epub", id: "id:a", path: "/Books/a.epub"),
                    fileEntry("notes.pdf", id: "id:pdf", path: "/Books/notes.pdf"),
                ],
                cursor: "c1",
                hasMore: true
            )
        )
        let nested = fileEntry("B.EPUB", id: "id:b", path: "/Books/Fiction/B.EPUB")
        await http.on("POST", listContinue, page([nested], cursor: "c2"))
        let source = try signedIn(http)
        let root = RemoteFolder(id: "id:books", name: "Books", displayPath: "/Books")

        let changes = try await collectChanges(source.enumerateEPUBs(under: root, since: nil))

        #expect(
            changes == [
                .reset,
                .upsert(book("a.epub", id: "id:a", path: "/Books/a.epub")),
                .upsert(book("B.EPUB", id: "id:b", path: "/Books/Fiction/B.EPUB")),
                .cursor(SyncCursor("c2")),
            ]
        )
        let first = await http.requests[0].jsonBody
        #expect(first["path"] as? String == "id:books")
        #expect(first["recursive"] as? Bool == true)
        #expect(first["include_deleted"] as? Bool == false)
        #expect(Set(await http.endpoints).isSubset(of: readOnlyEndpoints))
    }

    @Test("A later sync lists only the changes since the saved cursor")
    func incremental() async throws {
        let http = ScriptedHTTP()
        let changed = fileEntry("a.epub", id: "id:a", path: "/Books/a.epub", hash: "hash-2")
        await http.on("POST", listContinue, page([changed], cursor: "c3", hasMore: true), page([], cursor: "c4"))
        let source = try signedIn(http)

        let changes = try await collectChanges(source.enumerateEPUBs(under: .root, since: SyncCursor("c2")))

        #expect(
            changes == [
                .upsert(book("a.epub", id: "id:a", path: "/Books/a.epub", hash: "hash-2")),
                .cursor(SyncCursor("c4")),
            ]
        )
        let requests = await http.requests
        #expect(requests.map { $0.jsonBody["cursor"] as? String } == ["c2", "c3"])
    }

    @Test("A deletion in the changes falls back to a full listing, which shows what's gone")
    func deletionFallsBack() async throws {
        let http = ScriptedHTTP()
        await http.on("POST", listContinue, page([deletedEntry("old.epub", path: "/Books/old.epub")], cursor: "c3"))
        await http.on("POST", listFolder, page([fileEntry("a.epub", id: "id:a", path: "/Books/a.epub")], cursor: "c5"))
        let source = try signedIn(http)
        let root = RemoteFolder(id: "id:books", name: "Books", displayPath: "/Books")

        let changes = try await collectChanges(source.enumerateEPUBs(under: root, since: SyncCursor("c2")))

        #expect(
            changes == [.reset, .upsert(book("a.epub", id: "id:a", path: "/Books/a.epub")), .cursor(SyncCursor("c5"))]
        )
    }

    @Test("A cursor Dropbox has reset falls back to a full listing")
    func resetFallsBack() async throws {
        let http = ScriptedHTTP()
        let reset = #"{"error_summary":"reset/..","error":{".tag":"reset"}}"#
        await http.on("POST", listContinue, .json(reset, status: 409))
        await http.on("POST", listFolder, page([], cursor: "c9"))
        let source = try signedIn(http)

        let changes = try await collectChanges(source.enumerateEPUBs(under: .root, since: SyncCursor("c2")))

        #expect(changes == [.reset, .cursor(SyncCursor("c9"))])
    }

    // MARK: Auth expiry and limits

    @Test("A 401 refreshes the token once and retries with the new one")
    func refreshesOn401() async throws {
        let http = ScriptedHTTP()
        await http.on("POST", listFolder, .json(#"{"error_summary":"expired_access_token/"}"#, status: 401))
        await http.on("POST", listFolder, page([], cursor: "c1"))
        await http.on("POST", tokenEndpoint, tokenReply(access: "access-2"))
        let store = InMemoryTokenStore()
        let source = try signedIn(http, store: store)

        let folders = try await source.listFolders(in: nil)

        #expect(folders.isEmpty)
        let requests = await http.requests
        #expect(requests.map(\.bearer) == ["Bearer access-1", nil, "Bearer access-2"])
        #expect(try store.tokens(forSource: sourceId)?.accessToken == "access-2")
    }

    @Test("A second 401 after a refresh means the source must be linked again")
    func secondUnauthorized() async throws {
        let http = ScriptedHTTP()
        let unauthorized = ScriptedHTTP.Reply.json(#"{"error_summary":"invalid_access_token/"}"#, status: 401)
        await http.on("POST", listFolder, unauthorized, unauthorized)
        await http.on("POST", tokenEndpoint, tokenReply(access: "access-2"))
        let source = try signedIn(http)

        await #expect(throws: RemoteSourceError.needsRelink) { try await source.listFolders(in: nil) }
    }

    @Test("A refresh Dropbox rejects (access revoked) means the source must be linked again")
    func refreshRejected() async throws {
        let http = ScriptedHTTP()
        await http.on("POST", listFolder, .json(#"{"error_summary":"expired_access_token/"}"#, status: 401))
        await http.on("POST", tokenEndpoint, .json(#"{"error":"invalid_grant"}"#, status: 400))
        let source = try signedIn(http)

        await #expect(throws: RemoteSourceError.needsRelink) {
            try await collectChanges(source.enumerateEPUBs(under: .root, since: nil))
        }
    }

    @Test("A 429 is rateLimited with Dropbox's Retry-After")
    func rateLimited() async throws {
        let http = ScriptedHTTP()
        await http.on("POST", listFolder, ScriptedHTTP.Reply(status: 429, body: "", headers: ["Retry-After": "30"]))
        let source = try signedIn(http)

        await #expect(throws: RemoteSourceError.rateLimited(retryAfter: 30)) {
            try await collectChanges(source.enumerateEPUBs(under: .root, since: nil))
        }
    }

    // MARK: Reading

    @Test("Ranged reads send the file's id in Dropbox-API-Arg and a Range header")
    func rangedRead() async throws {
        let http = ScriptedHTTP()
        let range = ["Content-Range": "bytes 10-19/5000"]
        let partial = ScriptedHTTP.Reply(status: 206, body: "0123456789", headers: range)
        await http.on("POST", fileDownload, partial)
        let source = try signedIn(http)
        let reader = try #require(source.byteRangeReader(for: book("a.epub", id: "id:a", path: "/Books/a.epub")))

        let data = try await reader.read(10..<20)

        #expect(data == Data("0123456789".utf8))
        let request = try #require(await http.requests.first)
        #expect(request.value(forHTTPHeaderField: "Range") == "bytes=10-19")
        #expect(request.value(forHTTPHeaderField: "Dropbox-API-Arg") == #"{"path":"id:a"}"#)
        #expect(request.bearer == "Bearer access-1")
        #expect(request.httpBody == nil)
    }

    @Test("The length comes from Content-Range when the listing had no size")
    func lengthFromContentRange() async throws {
        let http = ScriptedHTTP()
        await http.on(
            "POST",
            fileDownload,
            ScriptedHTTP.Reply(status: 206, body: "P", headers: ["Content-Range": "bytes 0-0/5000"])
        )
        let source = try signedIn(http)
        var file = book("a.epub", id: "id:a", path: "/Books/a.epub")
        file.size = nil
        let reader = try #require(source.byteRangeReader(for: file))

        #expect(try await reader.length() == 5000)
    }

    @Test("A whole file in answer to a ranged read is rangeNotSupported, so the book is downloaded instead")
    func rangeIgnored() async throws {
        let http = ScriptedHTTP()
        await http.on("POST", fileDownload, ScriptedHTTP.Reply(status: 200, body: "whole file"))
        let source = try signedIn(http)
        let reader = try #require(source.byteRangeReader(for: book("a.epub", id: "id:a", path: "/Books/a.epub")))

        await #expect(throws: ByteRangeError.rangeNotSupported) { try await reader.read(0..<4) }
    }

    @Test("Non-ASCII in the Dropbox-API-Arg header is escaped")
    func headerIsASCII() throws {
        let json = try DropboxRemoteSource.headerJSON(["path": "/Bücher/Ωmega.epub"])
        let isASCII = json.unicodeScalars.allSatisfy { $0.isASCII }
        #expect(isASCII)
        #expect(json.contains(#"\u00fc"#))
        #expect(json.contains(#"\u03a9"#))
    }

    @Test("download() writes the whole file")
    func download() async throws {
        let http = ScriptedHTTP()
        await http.on("POST", fileDownload, ScriptedHTTP.Reply(status: 200, body: "epub bytes"))
        let source = try signedIn(http)
        let destination = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).epub")
        defer { try? FileManager.default.removeItem(at: destination) }

        try await source.download(book("a.epub", id: "id:a", path: "/Books/a.epub"), to: destination) { _ in }

        #expect(try Data(contentsOf: destination) == Data("epub bytes".utf8))
        #expect(await http.requests.first?.value(forHTTPHeaderField: "Range") == nil)
        #expect(Set(await http.endpoints).isSubset(of: readOnlyEndpoints))
    }

    @Test("Downloading a file that's gone is notFound and leaves nothing behind")
    func downloadMissing() async throws {
        let http = ScriptedHTTP()
        await http.on("POST", fileDownload, .json(#"{"error_summary":"path/not_found/.."}"#, status: 409))
        let source = try signedIn(http)
        let destination = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).epub")

        await #expect(throws: RemoteSourceError.notFound) {
            try await source.download(book("a.epub", id: "id:a", path: "/Books/a.epub"), to: destination) { _ in }
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }
}
