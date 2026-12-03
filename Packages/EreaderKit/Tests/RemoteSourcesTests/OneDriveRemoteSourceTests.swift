import Core
import Foundation
import RemoteSourcesTesting
import Testing

@testable import RemoteSources

// Replies follow the shapes in the Microsoft Graph documentation, with made-up ids, names, and tokens.

private let tokenEndpoint = "https://login.microsoftonline.com/common/oauth2/v2.0/token"
private let graph = "https://graph.microsoft.com/v1.0"
private let downloadAddress = "https://public.dm.files.1drv.example/y4m-download-a"

private let sourceId = "source-1"

private func signedIn(
    _ http: ScriptedHTTP,
    store: InMemoryTokenStore = InMemoryTokenStore()
) throws -> OneDriveRemoteSource {
    try store.save(freshTokens(), forSource: sourceId)
    return OneDriveRemoteSource(
        clientId: "test-client-id",
        bundleIdentifier: "com.example.reader",
        sourceId: sourceId,
        store: store,
        http: http
    )
}

private func fileItem(_ name: String, id: String) -> String {
    let fields = [
        #""id":"\#(id)""#,
        #""name":"\#(name)""#,
        #""file":{"mimeType":"application/epub+zip"}"#,
        #""size":2000"#,
        #""cTag":"ctag-\#(id)""#,
        #""eTag":"etag-\#(id)""#,
        #""lastModifiedDateTime":"2026-03-01T10:00:00.12Z""#,
    ]
    return "{\(fields.joined(separator: ","))}"
}

private func folderItem(_ name: String, id: String) -> String {
    #"{"id":"\#(id)","name":"\#(name)","folder":{"childCount":1}}"#
}

private func children(_ items: [String], next: String? = nil) -> ScriptedHTTP.Reply {
    let nextField = next.map { #","@odata.nextLink":"\#($0)""# } ?? ""
    return .json(#"{"value":[\#(items.joined(separator: ","))]\#(nextField)}"#)
}

private func book(_ name: String, id: String, path: String) -> RemoteFile {
    RemoteFile(
        remoteId: id,
        displayPath: path,
        name: name,
        size: 2000,
        version: "ctag-\(id)",
        modifiedAt: ProviderDate.parse("2026-03-01T10:00:00.12Z")
    )
}

/// The item's metadata with its pre-authenticated download address.
private let addressReply = ScriptedHTTP.Reply.json(#"{"@microsoft.graph.downloadUrl":"\#(downloadAddress)"}"#)

private let booksFolder = RemoteFolder(id: "folder-books", name: "Books", displayPath: "/Books")

@Suite("OneDrive source")
struct OneDriveRemoteSourceTests {
    // MARK: Linking

    @Test("link() signs in, saves the tokens, and labels the account")
    func link() async throws {
        let http = ScriptedHTTP()
        await http.on("POST", tokenEndpoint, tokenReply(access: "access-1"))
        let me = #"{"displayName":"A Reader","mail":null,"userPrincipalName":"reader@example.com"}"#
        await http.on("GET", "\(graph)/me", .json(me))
        let store = InMemoryTokenStore()
        let source = OneDriveRemoteSource(
            clientId: "test-client-id",
            bundleIdentifier: "com.example.reader",
            sourceId: sourceId,
            store: store,
            http: http,
            authenticator: ApprovingAuthenticator()
        )

        let account = try await source.link()

        #expect(account.label == "reader@example.com")
        #expect(try store.tokens(forSource: sourceId)?.accessToken == "access-1")
        #expect(await http.requests.last?.bearer == "Bearer access-1")
    }

    @Test("The sign-in asks for read-only scopes and redirects to msauth.<bundle id>")
    func scopes() {
        let configuration = OneDriveRemoteSource.oauthConfiguration(
            clientId: "test-client-id",
            bundleIdentifier: "com.example.reader"
        )
        #expect(configuration.scopes == ["Files.Read", "User.Read", "offline_access"])
        #expect(configuration.redirectURI.absoluteString == "msauth.com.example.reader://auth")
    }

    @Test("unlink() deletes the tokens without any request")
    func unlink() async throws {
        let http = ScriptedHTTP()
        let store = InMemoryTokenStore()
        let source = try signedIn(http, store: store)

        try await source.unlink()

        #expect(try store.tokens(forSource: sourceId) == nil)
        #expect(await http.requests.isEmpty)
    }

    // MARK: Folders

    @Test("listFolders at the top of the drive returns folders only, sorted, across pages")
    func listTopFolders() async throws {
        let http = ScriptedHTTP()
        let next = "\(graph)/me/drive/root/children?$skiptoken=page2"
        await http.on(
            "GET",
            "\(graph)/me/drive/root/children",
            children([folderItem("Music", id: "f-music"), fileItem("a.epub", id: "a")], next: next),
            children([folderItem("Books", id: "f-books")])
        )
        let source = try signedIn(http)

        let folders = try await source.listFolders(in: nil)

        #expect(
            folders == [
                RemoteFolder(id: "f-books", name: "Books", displayPath: "/Books"),
                RemoteFolder(id: "f-music", name: "Music", displayPath: "/Music"),
            ]
        )
        let requests = await http.requests
        #expect(requests.count == 2)
        #expect(requests[1].url?.absoluteString == next)
        #expect(requests.allSatisfy { $0.bearer == "Bearer access-1" })
    }

    // MARK: Listing books

    @Test("Every listing walks the whole folder tree: reset, every EPUB, then a cursor")
    func walk() async throws {
        let http = ScriptedHTTP()
        let next = "\(graph)/me/drive/items/folder-books/children?$skiptoken=page2"
        await http.on(
            "GET",
            "\(graph)/me/drive/items/folder-books/children",
            children([fileItem("a.epub", id: "a"), folderItem("Fiction", id: "f-fic")], next: next),
            children([fileItem("notes.txt", id: "txt"), folderItem("Poetry", id: "f-poe")])
        )
        await http.on("GET", "\(graph)/me/drive/items/f-fic/children", children([fileItem("B.EPUB", id: "b")]))
        await http.on("GET", "\(graph)/me/drive/items/f-poe/children", children([]))
        let source = try signedIn(http)

        let changes = try await collectChanges(source.enumerateEPUBs(under: booksFolder, since: SyncCursor("walk:1")))

        #expect(
            changes.dropLast() == [
                .reset,
                .upsert(book("a.epub", id: "a", path: "/Books/a.epub")),
                .upsert(book("B.EPUB", id: "b", path: "/Books/Fiction/B.EPUB")),
            ]
        )
        if case .cursor(let cursor) = changes.last {
            #expect(cursor.rawValue.hasPrefix("walk:"))
        } else {
            Issue.record("The listing didn't end with a cursor")
        }
        #expect(await http.unusedReplies == 0)
        #expect(await http.endpoints.allSatisfy { $0.hasPrefix("GET graph.microsoft.com/v1.0/me/drive/") })
    }

    @Test("A next-page link that isn't on Graph is refused and never sent the token")
    func untrustedNextLink() async throws {
        let http = ScriptedHTTP()
        let next = "https://graph.example.com/v1.0/me/drive/items/folder-books/children?$skiptoken=page2"
        await http.on("GET", "\(graph)/me/drive/items/folder-books/children", children([], next: next))
        let source = try signedIn(http)

        await #expect(throws: RemoteHTTPError.untrustedURL) {
            try await collectChanges(source.enumerateEPUBs(under: booksFolder, since: nil))
        }
        #expect(await http.requests.count == 1)
    }

    @Test("A 401 from Graph refreshes the token once and retries")
    func refreshesOn401() async throws {
        let http = ScriptedHTTP()
        await http.on(
            "GET",
            "\(graph)/me/drive/root/children",
            .json(#"{"error":{"code":"InvalidAuthenticationToken"}}"#, status: 401),
            children([])
        )
        await http.on("POST", tokenEndpoint, tokenReply(access: "access-2"))
        let source = try signedIn(http)

        _ = try await source.listFolders(in: nil)

        #expect(await http.requests.map(\.bearer) == ["Bearer access-1", nil, "Bearer access-2"])
    }

    @Test("A refresh Microsoft rejects means the source must be linked again")
    func refreshRejected() async throws {
        let http = ScriptedHTTP()
        await http.on(
            "GET",
            "\(graph)/me/drive/root/children",
            .json(#"{"error":{"code":"InvalidAuthenticationToken"}}"#, status: 401)
        )
        await http.on("POST", tokenEndpoint, .json(#"{"error":"invalid_grant"}"#, status: 400))
        let source = try signedIn(http)

        await #expect(throws: RemoteSourceError.needsRelink) { try await source.listFolders(in: nil) }
    }

    @Test("A throttled request is rateLimited with Graph's Retry-After")
    func rateLimited() async throws {
        let http = ScriptedHTTP()
        let throttled = ScriptedHTTP.Reply(status: 429, body: "", headers: ["Retry-After": "12"])
        await http.on("GET", "\(graph)/me/drive/items/folder-books/children", throttled)
        let source = try signedIn(http)

        await #expect(throws: RemoteSourceError.rateLimited(retryAfter: 12)) {
            try await collectChanges(source.enumerateEPUBs(under: booksFolder, since: nil))
        }
    }

    // MARK: Reading

    @Test("download() fetches the download address with the token, then the file without it")
    func download() async throws {
        let http = ScriptedHTTP()
        await http.on("GET", "\(graph)/me/drive/items/a", addressReply)
        await http.on("GET", downloadAddress, ScriptedHTTP.Reply(status: 200, body: "epub bytes"))
        let source = try signedIn(http)
        let destination = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).epub")
        defer { try? FileManager.default.removeItem(at: destination) }

        try await source.download(book("a.epub", id: "a", path: "/Books/a.epub"), to: destination) { _ in }

        #expect(try Data(contentsOf: destination) == Data("epub bytes".utf8))
        let requests = await http.requests
        #expect(requests.map(\.bearer) == ["Bearer access-1", nil])
        #expect(requests.allSatisfy { $0.httpMethod == "GET" })
    }

    @Test("A download address that isn't HTTPS is refused")
    func insecureDownloadAddress() async throws {
        let http = ScriptedHTTP()
        let insecure = #"{"@microsoft.graph.downloadUrl":"http://public.dm.files.1drv.example/y4m"}"#
        await http.on("GET", "\(graph)/me/drive/items/a", .json(insecure))
        let source = try signedIn(http)
        let destination = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).epub")

        await #expect(throws: RemoteHTTPError.untrustedURL) {
            try await source.download(book("a.epub", id: "a", path: "/Books/a.epub"), to: destination) { _ in }
        }
        #expect(await http.requests.count == 1)
    }

    @Test("Downloading a file that's gone is notFound")
    func downloadMissing() async throws {
        let http = ScriptedHTTP()
        await http.on("GET", "\(graph)/me/drive/items/a", .json(#"{"error":{"code":"itemNotFound"}}"#, status: 404))
        let source = try signedIn(http)
        let destination = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).epub")

        await #expect(throws: RemoteSourceError.notFound) {
            try await source.download(book("a.epub", id: "a", path: "/Books/a.epub"), to: destination) { _ in }
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    @Test("Ranged reads go to the download address with a Range header and no token")
    func rangedRead() async throws {
        let http = ScriptedHTTP()
        await http.on("GET", "\(graph)/me/drive/items/a", addressReply)
        let range = ["Content-Range": "bytes 0-3/2000"]
        await http.on(
            "GET",
            downloadAddress,
            ScriptedHTTP.Reply(status: 206, body: "PK\u{3}\u{4}", headers: range),
            ScriptedHTTP.Reply(status: 206, body: "tail", headers: range)
        )
        let source = try signedIn(http)
        let reader = try #require(source.byteRangeReader(for: book("a.epub", id: "a", path: "/Books/a.epub")))

        #expect(try await reader.read(0..<4) == Data("PK\u{3}\u{4}".utf8))
        #expect(try await reader.read(1996..<2000) == Data("tail".utf8))

        let requests = await http.requests
        // The address is fetched once and reused.
        #expect(requests.count == 3)
        #expect(requests[1].value(forHTTPHeaderField: "Range") == "bytes=0-3")
        #expect(requests[2].value(forHTTPHeaderField: "Range") == "bytes=1996-1999")
        #expect(requests.dropFirst().allSatisfy { $0.bearer == nil })
    }

    @Test("An expired download address is fetched again once")
    func expiredAddress() async throws {
        let http = ScriptedHTTP()
        await http.on("GET", "\(graph)/me/drive/items/a", addressReply, addressReply)
        await http.on(
            "GET",
            downloadAddress,
            ScriptedHTTP.Reply(status: 403, body: ""),
            ScriptedHTTP.Reply(status: 206, body: "PK", headers: ["Content-Range": "bytes 0-1/2000"])
        )
        let source = try signedIn(http)
        let reader = try #require(source.byteRangeReader(for: book("a.epub", id: "a", path: "/Books/a.epub")))

        #expect(try await reader.read(0..<2) == Data("PK".utf8))
        #expect(await http.requests.count == 4)
    }

    @Test("A whole file in answer to a ranged read is rangeNotSupported")
    func rangeIgnored() async throws {
        let http = ScriptedHTTP()
        await http.on("GET", "\(graph)/me/drive/items/a", addressReply)
        await http.on("GET", downloadAddress, ScriptedHTTP.Reply(status: 200, body: "whole file"))
        let source = try signedIn(http)
        let reader = try #require(source.byteRangeReader(for: book("a.epub", id: "a", path: "/Books/a.epub")))

        await #expect(throws: ByteRangeError.rangeNotSupported) { try await reader.read(0..<4) }
    }
}
