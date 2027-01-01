import Core
import Foundation

/// OneDrive, through Microsoft Graph with read-only permissions (P2.6). See docs/REMOTE_SOURCES.md#onedrive-specifics.
///
/// - Sign-in: OAuth with PKCE against the Microsoft identity platform (personal and work or school accounts).
/// - Listing: a breadth-first walk of `children` from the chosen folder, every time, which works for every kind
///   of account. So each listing is a full one (`.reset` first). Graph's `delta` feed would make later syncs
///   cheaper on personal accounts; it can come later.
/// - Reading: the item's pre-authenticated download address, with `Range` for metadata. That address is never
///   sent the bearer token.
public struct OneDriveRemoteSource: RemoteSource {
    public let kind = SourceKind.oneDrive
    let content: LibraryContent
    let sourceId: String
    let client: OAuthClient
    let tokens: TokenProvider
    let api: AuthorizedHTTP
    let http: any HTTPClient
    let authenticator: (any WebAuthenticator)?

    static let graphHost = "graph.microsoft.com"
    static let childFields = "id,name,folder,file,size,cTag,eTag,lastModifiedDateTime"

    /// The OAuth settings for an app registration in Microsoft Entra. The redirect is `msauth.<bundle id>://auth`.
    public static func oauthConfiguration(clientId: String, bundleIdentifier: String) -> OAuthConfiguration {
        let base = "https://login.microsoftonline.com/common/oauth2/v2.0"
        return OAuthConfiguration(
            authorizeURL: URL(string: "\(base)/authorize") ?? URL(staticString: "https://login.microsoftonline.com/"),
            tokenURL: URL(string: "\(base)/token") ?? URL(staticString: "https://login.microsoftonline.com/"),
            clientId: clientId,
            redirectURI: URL(string: "msauth.\(bundleIdentifier)://auth") ?? URL(staticString: "msauth.invalid://auth"),
            scopes: ["Files.Read", "User.Read", "offline_access"],
            revocation: .none
        )
    }

    public init(
        clientId: String,
        bundleIdentifier: String,
        sourceId: String,
        store: any TokenStore,
        http: any HTTPClient = URLSession.ephemeralClient,
        authenticator: (any WebAuthenticator)? = nil,
        content: LibraryContent = .books
    ) {
        let configuration = Self.oauthConfiguration(clientId: clientId, bundleIdentifier: bundleIdentifier)
        let client = OAuthClient(configuration: configuration, http: http)
        let tokens = TokenProvider(client: client, store: store, sourceId: sourceId)
        self.content = content
        self.sourceId = sourceId
        self.client = client
        self.tokens = tokens
        self.api = AuthorizedHTTP(http: http, tokens: tokens)
        self.http = http
        self.authenticator = authenticator
    }

    // MARK: Linking

    public func link() async throws -> LinkedAccount {
        guard let authenticator else { throw RemoteSourceError.cancelled }
        try await tokens.signedIn(with: try await client.signIn(using: authenticator))
        // The label is only for Settings; linking doesn't fail without it.
        let me = Self.graphURL("/me", query: ["$select": "displayName,mail,userPrincipalName"])
        let user: GraphUser? = try? await get(me)
        return LinkedAccount(label: user?.mail ?? user?.userPrincipalName ?? user?.displayName)
    }

    /// Microsoft has no per-token revoke for these apps, so the tokens are only deleted. Settings links to the
    /// account's app permissions page for revoking access there.
    public func unlink() async throws {
        try await tokens.signOut()
    }

    // MARK: Listing

    public func listFolders(in folder: RemoteFolder?) async throws -> [RemoteFolder] {
        let parent = folder ?? .root
        var folders: [RemoteFolder] = []
        try await forEachChild(of: parent.id) { item in
            if item.folder != nil {
                let path = Self.join(parent.displayPath, item.name)
                folders.append(RemoteFolder(id: item.id, name: item.name, displayPath: path))
            }
        }
        return folders.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public func enumerateFiles(under root: RemoteFolder, since cursor: SyncCursor?) -> RemoteChangeStream {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await walk(root) { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// `.reset`, every book under `root` folder by folder, then a cursor (unused: the next listing is full too).
    private func walk(_ root: RemoteFolder, _ yield: (RemoteChange) -> Void) async throws {
        yield(.reset)
        var queue = [root]
        var visited: Set<String> = [root.id]
        var index = 0
        while index < queue.count {
            let folder = queue[index]
            index += 1
            try await forEachChild(of: folder.id) { item in
                let path = Self.join(folder.displayPath, item.name)
                if item.folder != nil {
                    if visited.insert(item.id).inserted {
                        queue.append(RemoteFolder(id: item.id, name: item.name, displayPath: path))
                    }
                } else if item.file != nil, content.matches(fileName: item.name) {
                    yield(.upsert(item.remoteFile(displayPath: path)))
                }
            }
        }
        yield(.cursor(SyncCursor("walk:\(Int(Date().timeIntervalSince1970))")))
    }

    /// Calls `body` with each child of a folder (`""` is the top of the drive), page by page.
    private func forEachChild(of folderId: String, _ body: (GraphDriveItem) throws -> Void) async throws {
        let path = folderId.isEmpty ? "/me/drive/root/children" : "/me/drive/items/\(folderId)/children"
        var next: URL? = Self.graphURL(path, query: ["$select": Self.childFields, "$top": "200"])
        while let url = next {
            try Task.checkCancellation()
            let page: GraphChildrenPage = try await get(url)
            for item in page.value { try body(item) }
            next = try page.nextLink.map(Self.trustedGraphURL)
        }
    }

    // MARK: Reading

    public func byteRangeReader(for file: RemoteFile) -> (any ByteRangeReading)? {
        OneDriveRangeReader(source: self, file: file)
    }

    public func download(
        _ file: RemoteFile,
        to destination: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        progress(0)
        var request = URLRequest(url: try await downloadURL(for: file.remoteId))
        request.httpMethod = "GET"
        let (data, response) = try await http.send(request)
        try HTTPStatus.checkRateLimit(response)
        switch response.statusCode {
        case 200: break
        case 404, 410: throw RemoteSourceError.notFound
        default: throw RemoteHTTPError.status(response.statusCode)
        }
        try DownloadedFile.write(data, to: destination)
        progress(1)
    }

    /// The item's short-lived, pre-authenticated download address. Only HTTPS is accepted.
    func downloadURL(for itemId: String) async throws -> URL {
        let item: GraphDownloadItem = try await get(Self.graphURL("/me/drive/items/\(itemId)", query: [:]))
        guard let text = item.downloadURL, let url = URL(string: text), url.scheme == "https" else {
            throw RemoteHTTPError.untrustedURL
        }
        return url
    }

    // MARK: API calls

    /// A Graph GET. `404` is `notFound`.
    func get<Result: Decodable>(_ url: URL) async throws -> Result {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await api.send(request)
        switch response.statusCode {
        case 200:
            guard let result = try? JSONDecoder().decode(Result.self, from: data) else {
                throw RemoteHTTPError.undecodableResponse
            }
            return result
        case 404, 410:
            throw RemoteSourceError.notFound
        default:
            throw RemoteHTTPError.status(response.statusCode)
        }
    }

    static func graphURL(_ path: String, query: [String: String]) -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = graphHost
        components.path = "/v1.0\(path)"
        if !query.isEmpty {
            components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        return components.url ?? URL(staticString: "https://graph.microsoft.com/v1.0/")
    }

    /// A next-page link from Graph. The bearer token goes with it, so it must be HTTPS on Graph's own host.
    static func trustedGraphURL(_ text: String) throws -> URL {
        guard let url = URL(string: text), url.scheme == "https", url.host == graphHost else {
            throw RemoteHTTPError.untrustedURL
        }
        return url
    }

    static func join(_ parent: String, _ name: String) -> String {
        parent.hasSuffix("/") ? "\(parent)\(name)" : "\(parent)/\(name)"
    }
}

/// Ranged reads of one OneDrive file for its metadata, from its pre-authenticated download address.
actor OneDriveRangeReader: ByteRangeReading {
    let source: OneDriveRemoteSource
    let file: RemoteFile
    private var address: URL?

    init(source: OneDriveRemoteSource, file: RemoteFile) {
        self.source = source
        self.file = file
    }

    func length() async throws -> Int64 {
        if let size = file.size { return size }
        let response = try await send(0..<1).1
        guard let total = HTTPStatus.totalLength(response) else { throw RemoteHTTPError.undecodableResponse }
        return total
    }

    func read(_ range: Range<Int64>) async throws -> Data {
        let (data, response) = try await send(range)
        return try HTTPStatus.rangedBody(data, response)
    }

    /// Sends the ranged GET, without the bearer token. An address that has expired (`401`, `403`) is fetched
    /// again once.
    private func send(_ range: Range<Int64>) async throws -> (Data, HTTPURLResponse) {
        var result = try await send(range, to: try await currentAddress())
        if result.1.statusCode == 401 || result.1.statusCode == 403 {
            address = nil
            result = try await send(range, to: try await currentAddress())
        }
        try HTTPStatus.checkRateLimit(result.1)
        _ = try HTTPStatus.rangedBody(result.0, result.1)
        return result
    }

    private func send(_ range: Range<Int64>, to url: URL) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(HTTPStatus.rangeHeader(range), forHTTPHeaderField: "Range")
        return try await source.http.send(request)
    }

    private func currentAddress() async throws -> URL {
        if let address { return address }
        let fresh = try await source.downloadURL(for: file.remoteId)
        address = fresh
        return fresh
    }
}

// MARK: - JSON

struct GraphDriveItem: Decodable {
    struct Folder: Decodable {}
    struct File: Decodable {}

    var id: String
    var name: String
    var folder: Folder?
    var file: File?
    var size: Int64?
    var cTag: String?
    var eTag: String?
    var lastModifiedDateTime: String?

    func remoteFile(displayPath: String) -> RemoteFile {
        RemoteFile(
            remoteId: id,
            displayPath: displayPath,
            name: name,
            size: size,
            version: cTag ?? eTag ?? "",
            modifiedAt: ProviderDate.parse(lastModifiedDateTime)
        )
    }
}

struct GraphChildrenPage: Decodable {
    enum CodingKeys: String, CodingKey {
        case value
        case nextLink = "@odata.nextLink"
    }

    var value: [GraphDriveItem]
    var nextLink: String?
}

struct GraphDownloadItem: Decodable {
    enum CodingKeys: String, CodingKey {
        case downloadURL = "@microsoft.graph.downloadUrl"
    }

    var downloadURL: String?
}

struct GraphUser: Decodable {
    var displayName: String?
    var mail: String?
    var userPrincipalName: String?
}
