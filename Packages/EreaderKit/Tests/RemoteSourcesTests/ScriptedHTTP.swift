import Foundation
import RemoteSources

/// Answers each request with the next reply scripted for its method, host, and path (the query is ignored, so
/// pages of one listing queue up in order), and records every request. Never touches the network: a request with
/// nothing scripted fails as if offline. The replies are written from each provider's API documentation, with
/// made-up ids and names.
actor ScriptedHTTP: HTTPClient {
    struct Reply: Sendable {
        var status: Int
        var body: String
        var headers: [String: String] = [:]

        static func json(_ body: String, status: Int = 200) -> Reply {
            Reply(status: status, body: body, headers: ["Content-Type": "application/json"])
        }
    }

    private var scripts: [String: [Reply]] = [:]
    private(set) var requests: [URLRequest] = []

    /// Queues `replies` for requests to `url` (scheme, host, and path; any query is ignored) with `method`.
    func on(_ method: String, _ url: String, _ replies: Reply...) {
        let key = Self.key(method: method, url: URL(string: url))
        scripts[key, default: []].append(contentsOf: replies)
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        let key = Self.key(method: request.httpMethod ?? "GET", url: request.url)
        guard var queue = scripts[key], !queue.isEmpty else { throw URLError(.notConnectedToInternet) }
        let reply = queue.removeFirst()
        scripts[key] = queue
        let url = request.url ?? URL(fileURLWithPath: "/")
        let response = HTTPURLResponse(
            url: url,
            statusCode: reply.status,
            httpVersion: nil,
            headerFields: reply.headers
        )
        return (Data(reply.body.utf8), response ?? HTTPURLResponse())
    }

    /// "POST api.dropboxapi.com/2/files/list_folder", for checking which endpoints a test reached.
    var endpoints: [String] {
        requests.map { Self.key(method: $0.httpMethod ?? "GET", url: $0.url) }
    }

    /// Replies scripted but never asked for.
    var unusedReplies: Int {
        scripts.values.reduce(0) { $0 + $1.count }
    }

    static func key(method: String, url: URL?) -> String {
        "\(method) \(url?.host ?? "")\(url?.path ?? "")"
    }
}

/// Signs in at once, echoing the request's `state` with a code, as if the user approved access.
struct ApprovingAuthenticator: WebAuthenticator {
    var code = "auth-code-1"

    func authenticate(url: URL, callbackScheme: String) async throws -> URL {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let state = items.first { $0.name == "state" }?.value ?? ""
        var callback = URLComponents()
        callback.scheme = callbackScheme
        callback.host = "auth"
        callback.queryItems = [URLQueryItem(name: "code", value: code), URLQueryItem(name: "state", value: state)]
        return callback.url ?? url
    }
}

/// A token endpoint reply.
func tokenReply(access: String, refresh: String? = "refresh-1", expiresIn: Int = 14_400) -> ScriptedHTTP.Reply {
    let refreshField = refresh.map { #","refresh_token":"\#($0)""# } ?? ""
    return .json(#"{"access_token":"\#(access)","token_type":"bearer","expires_in":\#(expiresIn)\#(refreshField)}"#)
}

/// Tokens good for hours, as after a sign-in.
func freshTokens(access: String = "access-1") -> OAuthTokens {
    OAuthTokens(accessToken: access, refreshToken: "refresh-1", expiresAt: Date().addingTimeInterval(3_600))
}

extension URLRequest {
    var bearer: String? {
        value(forHTTPHeaderField: "Authorization")
    }

    /// The JSON body as a dictionary.
    var jsonBody: [String: Any] {
        guard let httpBody, let object = try? JSONSerialization.jsonObject(with: httpBody) as? [String: Any] else {
            return [:]
        }
        return object
    }
}

/// Collects a listing, or the error it ended with.
func collectChanges(_ stream: RemoteChangeStream) async throws -> [RemoteChange] {
    var changes: [RemoteChange] = []
    for try await change in stream { changes.append(change) }
    return changes
}
