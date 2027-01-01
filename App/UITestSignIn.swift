#if DEBUG
    import Core
    import Foundation
    import LibraryServices
    import RemoteSources
    import UIKit

    /// UI tests only (`-UITestOneDrive`): OneDrive can be linked with a made-up sign-in page and a made-up drive, held
    /// in memory. Nothing reaches the network or the Keychain.
    enum UITestOneDrive {
        static let apps = OAuthApps(
            dropboxAppKey: nil,
            microsoftClientId: "uitest-client",
            bundleIdentifier: Bundle.main.bundleIdentifier ?? ""
        )
    }

    /// A page over the app with a *Continue* button. Like the system's sign-in page, it hands back the result while it
    /// is still closing. The made-up drive answers at once, so what the app shows next comes as early as it ever can.
    @MainActor
    final class UITestAuthenticator: WebAuthenticator {
        func authenticate(url: URL, callbackScheme: String) async throws -> URL {
            let state = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                .first { $0.name == "state" }?.value
            var callback = URLComponents()
            callback.scheme = callbackScheme
            callback.host = "auth"
            callback.queryItems = [
                URLQueryItem(name: "code", value: "uitest-code"), URLQueryItem(name: "state", value: state),
            ]
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            guard let result = callback.url,
                let root = scenes.flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController
            else { throw RemoteSourceError.cancelled }

            await withCheckedContinuation { continuation in
                let page = UIViewController()
                page.view.backgroundColor = .systemBackground
                let button = UIButton(
                    configuration: .filled(),
                    primaryAction: UIAction(title: "Continue") { [weak page] _ in
                        page?.dismiss(animated: true)
                        continuation.resume()
                    }
                )
                button.translatesAutoresizingMaskIntoConstraints = false
                page.view.addSubview(button)
                NSLayoutConstraint.activate([
                    button.centerXAnchor.constraint(equalTo: page.view.centerXAnchor),
                    button.centerYAnchor.constraint(equalTo: page.view.centerYAnchor),
                ])
                page.isModalInPresentation = true
                root.present(page, animated: true)
            }
            return result
        }
    }

    /// The made-up drive: one folder, "Books", with nothing in it.
    struct UITestDriveHTTP: HTTPClient {
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            guard let url = request.url,
                let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
            else { throw URLError(.badURL) }
            let body =
                switch url.path {
                case let path where path.hasSuffix("/token"):
                    #"{"access_token":"uitest","refresh_token":"uitest","token_type":"bearer","expires_in":3600}"#
                case let path where path.hasSuffix("/me"):
                    #"{"displayName":"UI Test"}"#
                case let path where path.hasSuffix("/root/children"):
                    #"{"value":[{"id":"books","name":"Books","folder":{}}]}"#
                default:
                    #"{"value":[]}"#
                }
            return (Data(body.utf8), response)
        }
    }

    final class UITestTokenStore: TokenStore, @unchecked Sendable {
        // Guarded by `lock`.
        private var storage: [String: OAuthTokens] = [:]
        private let lock = NSLock()

        func tokens(forSource sourceId: String) throws -> OAuthTokens? {
            lock.withLock { storage[sourceId] }
        }

        func save(_ tokens: OAuthTokens, forSource sourceId: String) throws {
            lock.withLock { storage[sourceId] = tokens }
        }

        func deleteTokens(forSource sourceId: String) throws {
            lock.withLock { _ = storage.removeValue(forKey: sourceId) }
        }

        func storedSourceIds() throws -> [String] {
            lock.withLock { Array(storage.keys) }
        }
    }
#endif
