import Core
import Foundation

/// Dropbox, through its HTTP API with read-only scopes (P2.5). See docs/REMOTE_SOURCES.md#dropbox-specifics.
///
/// - Sign-in: OAuth with PKCE in the system browser; tokens go to the Keychain under the source's id.
/// - Listing: `list_folder` (recursive) for a full listing, `list_folder/continue` with the saved cursor for
///   changes. A book's id is its Dropbox `id:`, which survives renames and moves. Deleted entries carry only a
///   path, not that id, and a deleted folder is one entry for all its books, so a change list with any deletion
///   is replaced by a full listing, which flags every book that's gone.
/// - Reading: `files/download`, with `Range` for metadata.
///
/// Every request is a read: the only POST bodies are list arguments, and unlinking only revokes the token.
public struct DropboxRemoteSource: RemoteSource {
    public let kind = SourceKind.dropbox
    let content: LibraryContent
    let sourceId: String
    let client: OAuthClient
    let tokens: TokenProvider
    let api: AuthorizedHTTP
    let authenticator: (any WebAuthenticator)?

    static let apiHost = "api.dropboxapi.com"
    static let contentHost = "content.dropboxapi.com"
    /// Entries per page; Dropbox's maximum is 2 000.
    static let pageLimit = 2_000

    /// The OAuth settings for an app key from the Dropbox App Console.
    public static func oauthConfiguration(appKey: String) -> OAuthConfiguration {
        OAuthConfiguration(
            authorizeURL: URL(staticString: "https://www.dropbox.com/oauth2/authorize"),
            tokenURL: URL(staticString: "https://api.dropboxapi.com/oauth2/token"),
            clientId: appKey,
            redirectURI: URL(string: "db-\(appKey)://2/token") ?? URL(staticString: "db-invalid://2/token"),
            scopes: ["account_info.read", "files.metadata.read", "files.content.read"],
            extraAuthorizeParameters: ["token_access_type": "offline"],
            revocation: .bearerPost(URL(staticString: "https://api.dropboxapi.com/2/auth/token/revoke"))
        )
    }

    /// `sourceId` is the `library_source` row the tokens belong to; when linking, the id the new row will have.
    public init(
        appKey: String,
        sourceId: String,
        store: any TokenStore,
        http: any HTTPClient = URLSession.ephemeralClient,
        authenticator: (any WebAuthenticator)? = nil,
        content: LibraryContent = .books
    ) {
        let client = OAuthClient(configuration: Self.oauthConfiguration(appKey: appKey), http: http)
        let tokens = TokenProvider(client: client, store: store, sourceId: sourceId)
        self.content = content
        self.sourceId = sourceId
        self.client = client
        self.tokens = tokens
        self.api = AuthorizedHTTP(http: http, tokens: tokens)
        self.authenticator = authenticator
    }

    // MARK: Linking

    public func link() async throws -> LinkedAccount {
        guard let authenticator else { throw RemoteSourceError.cancelled }
        try await tokens.signedIn(with: try await client.signIn(using: authenticator))
        // The label is only for Settings; linking doesn't fail without it.
        let account = try? await currentAccount()
        return LinkedAccount(label: account?.email ?? account?.name?.displayName)
    }

    private func currentAccount() async throws -> DropboxAccount {
        try await rpc("users/get_current_account", body: nil as DropboxNoArguments?)
    }

    public func unlink() async throws {
        try await tokens.signOut()
    }

    // MARK: Listing

    public func listFolders(in folder: RemoteFolder?) async throws -> [RemoteFolder] {
        var folders: [RemoteFolder] = []
        var page: DropboxListFolderResult = try await rpc(
            "files/list_folder",
            body: DropboxListFolderArguments(path: folder?.id ?? "", recursive: false)
        )
        while true {
            for entry in page.entries where entry.tag == "folder" {
                let id = entry.id ?? entry.pathLower ?? ""
                let path = entry.pathDisplay ?? "/\(entry.name)"
                folders.append(RemoteFolder(id: id, name: entry.name, displayPath: path))
            }
            guard page.hasMore else { break }
            try Task.checkCancellation()
            page = try await rpc("files/list_folder/continue", body: DropboxContinueArguments(cursor: page.cursor))
        }
        return folders.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public func enumerateFiles(under root: RemoteFolder, since cursor: SyncCursor?) -> RemoteChangeStream {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    if let cursor, let changes = try await changes(since: cursor) {
                        for change in changes { continuation.yield(change) }
                    } else {
                        try await fullListing(of: root) { continuation.yield($0) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Every book under `root`: `.reset`, the books page by page, then the cursor.
    private func fullListing(of root: RemoteFolder, _ yield: (RemoteChange) -> Void) async throws {
        yield(.reset)
        var page: DropboxListFolderResult = try await rpc(
            "files/list_folder",
            body: DropboxListFolderArguments(path: root.id, recursive: true)
        )
        while true {
            for entry in page.entries {
                if let file = entry.file(for: content) { yield(.upsert(file)) }
            }
            guard page.hasMore else { break }
            try Task.checkCancellation()
            page = try await rpc("files/list_folder/continue", body: DropboxContinueArguments(cursor: page.cursor))
        }
        yield(.cursor(SyncCursor(page.cursor)))
    }

    /// The books added or changed since `cursor`, then the new cursor. Nil when a full listing is needed instead:
    /// Dropbox reset the cursor, or something was deleted (see the type's notes).
    private func changes(since cursor: SyncCursor) async throws -> [RemoteChange]? {
        var changes: [RemoteChange] = []
        var next = cursor.rawValue
        while true {
            let page: DropboxListFolderResult
            do {
                page = try await rpc("files/list_folder/continue", body: DropboxContinueArguments(cursor: next))
            } catch let error as DropboxAPIError where error.isReset {
                return nil
            }
            for entry in page.entries {
                if entry.tag == "deleted" { return nil }
                if let file = entry.file(for: content) { changes.append(.upsert(file)) }
            }
            next = page.cursor
            guard page.hasMore else { break }
            try Task.checkCancellation()
        }
        changes.append(.cursor(SyncCursor(next)))
        return changes
    }

    // MARK: Reading

    public func byteRangeReader(for file: RemoteFile) -> (any ByteRangeReading)? {
        DropboxRangeReader(source: self, file: file)
    }

    public func download(
        _ file: RemoteFile,
        to destination: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        progress(0)
        let (data, response) = try await api.send(try downloadRequest(for: file.remoteId, range: nil))
        switch response.statusCode {
        case 200: break
        case 409: throw RemoteSourceError.notFound
        default: throw RemoteHTTPError.status(response.statusCode)
        }
        try DownloadedFile.write(data, to: destination)
        progress(1)
    }

    /// `files/download` for the file, with a `Range` header for part of it.
    func downloadRequest(for path: String, range: Range<Int64>?) throws -> URLRequest {
        var request = URLRequest(url: Self.url(host: Self.contentHost, endpoint: "files/download"))
        request.httpMethod = "POST"
        request.setValue(try Self.headerJSON(["path": path]), forHTTPHeaderField: "Dropbox-API-Arg")
        if let range { request.setValue(HTTPStatus.rangeHeader(range), forHTTPHeaderField: "Range") }
        return request
    }

    // MARK: API calls

    /// An RPC endpoint on `api.dropboxapi.com`: JSON in (or no body), JSON out. A `409` is the endpoint's own
    /// error: a missing path becomes `notFound`, anything else a `DropboxAPIError` with Dropbox's summary.
    func rpc<Body: Encodable, Result: Decodable>(_ endpoint: String, body: Body?) async throws -> Result {
        var request = URLRequest(url: Self.url(host: Self.apiHost, endpoint: endpoint))
        request.httpMethod = "POST"
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder.dropbox.encode(body)
        }
        let (data, response) = try await api.send(request)
        switch response.statusCode {
        case 200:
            guard let result = try? JSONDecoder.dropbox.decode(Result.self, from: data) else {
                throw RemoteHTTPError.undecodableResponse
            }
            return result
        case 409:
            let summary = (try? JSONDecoder.dropbox.decode(DropboxErrorBody.self, from: data))?.errorSummary ?? ""
            if summary.contains("not_found") { throw RemoteSourceError.notFound }
            throw DropboxAPIError(summary: summary)
        default:
            throw RemoteHTTPError.status(response.statusCode)
        }
    }

    static func url(host: String, endpoint: String) -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = "/2/\(endpoint)"
        return components.url ?? URL(staticString: "https://api.dropboxapi.com/")
    }

    /// JSON for the `Dropbox-API-Arg` header, which must be ASCII: other characters are escaped as `\uXXXX`.
    static func headerJSON(_ value: [String: String]) throws -> String {
        let json = String(decoding: try JSONEncoder.dropbox.encode(value), as: UTF8.self)
        var ascii = ""
        for unit in json.utf16 {
            if unit < 0x80 {
                ascii.unicodeScalars.append(Unicode.Scalar(UInt8(unit)))
            } else {
                ascii += String(format: "\\u%04x", unit)
            }
        }
        return ascii
    }
}

/// Ranged reads of one Dropbox file for its metadata.
struct DropboxRangeReader: ByteRangeReading {
    let source: DropboxRemoteSource
    let file: RemoteFile

    func length() async throws -> Int64 {
        if let size = file.size { return size }
        let request = try source.downloadRequest(for: file.remoteId, range: 0..<1)
        let (data, response) = try await source.api.send(request)
        _ = try HTTPStatus.rangedBody(data, response)
        guard let total = HTTPStatus.totalLength(response) else { throw RemoteHTTPError.undecodableResponse }
        return total
    }

    func read(_ range: Range<Int64>) async throws -> Data {
        let request = try source.downloadRequest(for: file.remoteId, range: range)
        let (data, response) = try await source.api.send(request)
        return try HTTPStatus.rangedBody(data, response)
    }
}

/// A Dropbox endpoint error other than a missing path, such as `reset/` for a cursor that's no longer valid.
struct DropboxAPIError: Error, Equatable {
    var summary: String

    var isReset: Bool { summary.hasPrefix("reset") }
}

// MARK: - JSON

struct DropboxNoArguments: Encodable {}

struct DropboxListFolderArguments: Encodable {
    var path: String
    var recursive: Bool
    var includeDeleted = false
    var limit = DropboxRemoteSource.pageLimit
}

struct DropboxContinueArguments: Encodable {
    var cursor: String
}

struct DropboxListFolderResult: Decodable {
    var entries: [DropboxEntry]
    var cursor: String
    var hasMore: Bool
}

struct DropboxEntry: Decodable {
    enum CodingKeys: String, CodingKey {
        case tag = ".tag"
        case name, id, pathDisplay, pathLower, size, contentHash, rev, serverModified
    }

    /// "file", "folder", or "deleted".
    var tag: String
    var name: String
    var id: String?
    var pathDisplay: String?
    var pathLower: String?
    var size: Int64?
    var contentHash: String?
    var rev: String?
    var serverModified: String?

    /// The entry as a book or comic chapter, if it's a file of that kind.
    func file(for content: LibraryContent) -> RemoteFile? {
        guard tag == "file", let id, content.matches(fileName: name) else { return nil }
        return RemoteFile(
            remoteId: id,
            displayPath: pathDisplay ?? "/\(name)",
            name: name,
            size: size,
            version: contentHash ?? rev ?? "",
            modifiedAt: ProviderDate.parse(serverModified)
        )
    }
}

struct DropboxAccount: Decodable {
    struct Name: Decodable {
        var displayName: String?
    }

    var email: String?
    var name: Name?
}

struct DropboxErrorBody: Decodable {
    var errorSummary: String?
}

extension JSONEncoder {
    static var dropbox: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = .sortedKeys
        return encoder
    }
}

extension JSONDecoder {
    static var dropbox: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }
}

extension URL {
    /// A URL from a literal in the source. A typo fails loudly in tests rather than being force-unwrapped.
    init(staticString: StaticString) {
        guard let url = URL(string: "\(staticString)") else { preconditionFailure("Bad URL literal \(staticString)") }
        self = url
    }
}
