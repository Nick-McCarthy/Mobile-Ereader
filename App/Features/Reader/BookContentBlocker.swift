import WebKit

/// Keeps book content offline (A2.1, docs/READER.md#performance--safety): a WebKit content rule list, added to
/// every web view Readium creates, that blocks any load leaving the publication. Readium serves the book and its
/// own assets from its `readium:` scheme, which isn't blocked; `data:` and `blob:` stay inside the page.
///
/// Readium starts a spread's first load in its initialiser, just before `navigator(_:setupUserScripts:)`. That's
/// still in time: the page is served by a scheme handler on the main thread, so nothing it references can load
/// before the delegate method returns and the rule list is in place.
enum BookContentBlocker {
    static let identifier = "book-content-offline"

    /// Blocks web, socket, FTP, and file URLs, for every resource type: images, scripts, styles, fonts, `fetch`
    /// and XHR, frames, media, and the page itself (a script or `<meta>` refresh moving it to a web page).
    /// One rule per scheme: WebKit's `url-filter` patterns don't support alternation (`|`).
    static let rules = """
        [
          {"trigger": {"url-filter": "^https?:", "url-filter-is-case-sensitive": false}, "action": {"type": "block"}},
          {"trigger": {"url-filter": "^wss?:", "url-filter-is-case-sensitive": false}, "action": {"type": "block"}},
          {"trigger": {"url-filter": "^ftp:", "url-filter-is-case-sensitive": false}, "action": {"type": "block"}},
          {"trigger": {"url-filter": "^file:", "url-filter-is-case-sensitive": false}, "action": {"type": "block"}}
        ]
        """

    /// The compiled rule list. Throws if WebKit can't compile it; the reader then refuses to open the book
    /// rather than show it without the block.
    @MainActor
    static func ruleList() async throws -> WKContentRuleList {
        let store = WKContentRuleListStore.default()
        let list: WKContentRuleList? = try await store?.compileContentRuleList(
            forIdentifier: identifier,
            encodedContentRuleList: rules
        )
        guard let list else { throw BookContentBlockerError.unavailable }
        return list
    }
}

enum BookContentBlockerError: Error {
    case unavailable
}
