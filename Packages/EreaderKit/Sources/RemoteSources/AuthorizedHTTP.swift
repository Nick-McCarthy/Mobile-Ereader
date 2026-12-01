import Core
import Foundation

/// An unexpected answer from a provider's API. The status only, never the body, so nothing a server sends ends
/// up in a sync message.
public enum RemoteHTTPError: Error, Equatable, Sendable {
    /// A status the adapter doesn't handle, such as 500.
    case status(Int)
    /// A 2xx answer whose body couldn't be read.
    case undecodableResponse
    /// A link from the provider (a next page or a download address) that isn't HTTPS or points at a host
    /// it shouldn't, so the request isn't sent.
    case untrustedURL
}

/// Sends a linked source's API requests with its bearer token (P2.5, P2.6).
///
/// A `401` refreshes the token once and retries; a second `401` means the grant is gone, so the source needs
/// re-linking (docs/REMOTE_SOURCES.md#robustness). Rate limits (`429`, `503`) become
/// `RemoteSourceError.rateLimited` with the provider's `Retry-After`, which `SyncEngine` retries.
struct AuthorizedHTTP: Sendable {
    let http: any HTTPClient
    let tokens: TokenProvider

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var authorized = request
        authorized.setValue("Bearer \(try await tokens.validAccessToken())", forHTTPHeaderField: "Authorization")
        var (data, response) = try await http.send(authorized)
        if response.statusCode == 401 {
            authorized.setValue("Bearer \(try await tokens.forceRefresh())", forHTTPHeaderField: "Authorization")
            (data, response) = try await http.send(authorized)
            if response.statusCode == 401 { throw RemoteSourceError.needsRelink }
        }
        try HTTPStatus.checkRateLimit(response)
        return (data, response)
    }
}

enum HTTPStatus {
    /// Throws `rateLimited` for `429` and `503`, with the `Retry-After` seconds when the provider sends them.
    static func checkRateLimit(_ response: HTTPURLResponse) throws {
        guard response.statusCode == 429 || response.statusCode == 503 else { return }
        let retryAfter = response.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init)
        throw RemoteSourceError.rateLimited(retryAfter: retryAfter)
    }

    /// The bytes of a ranged read: `206` with the bytes, or `rangeNotSupported` when the server sent the whole
    /// file (`200`), which `RemoteZipReader` answers by downloading it instead.
    static func rangedBody(_ data: Data, _ response: HTTPURLResponse) throws -> Data {
        switch response.statusCode {
        case 206: return data
        case 200: throw ByteRangeError.rangeNotSupported
        case 404, 409, 410: throw RemoteSourceError.notFound
        default: throw RemoteHTTPError.status(response.statusCode)
        }
    }

    /// The total size from a `Content-Range: bytes 0-0/12345` header, if there is one.
    static func totalLength(_ response: HTTPURLResponse) -> Int64? {
        guard let header = response.value(forHTTPHeaderField: "Content-Range"),
            let slash = header.lastIndex(of: "/")
        else { return nil }
        return Int64(header[header.index(after: slash)...])
    }

    /// `bytes=a-b` for a half-open range (HTTP ranges include their last byte).
    static func rangeHeader(_ range: Range<Int64>) -> String {
        "bytes=\(range.lowerBound)-\(range.upperBound - 1)"
    }
}

/// Dates in provider JSON: ISO 8601, with or without fractional seconds ("2017-06-08T21:12:26.73Z").
enum ProviderDate {
    static func parse(_ text: String?) -> Date? {
        guard let text else { return nil }
        if let date = try? Date(text, strategy: .iso8601) { return date }
        return try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }
}

/// Writes a downloaded file in one step, so a cancelled or failed download never leaves half a file at
/// `destination`.
enum DownloadedFile {
    static func write(_ data: Data, to destination: URL) throws {
        try data.write(to: destination, options: .atomic)
    }
}
