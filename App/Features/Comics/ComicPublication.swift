import EPUBMetadata
import Foundation
import ReadiumShared

/// A chapter as a publication Readium can show: one page of HTML with the chapter's pictures stacked, so Readium's EPUB
/// navigator scrolls it from top to bottom. (Opened as a CBZ, Readium would only turn it page by page.)
/// See docs/COMICS.md#reading-a-chapter.
///
/// The HTML is written here from page numbers and sizes only: no name or text from the untrusted archive goes in it.
enum ComicPublication {
    static let pageHREF = "chapter.xhtml"

    @MainActor
    static func make(title: String, pages: [ComicPage], archive: ComicArchive) -> Publication {
        let container = ComicContainer(pages: pages, archive: archive)
        return Publication(
            manifest: Manifest(
                metadata: Metadata(conformsTo: [.epub], title: title, layout: .reflowable),
                readingOrder: [Link(href: pageHREF, mediaType: .xhtml)],
                resources: container.names.enumerated().map { index, name in
                    Link(href: name, mediaType: MediaType(pages[index].mediaType))
                }
            ),
            container: container,
            servicesBuilder: PublicationServicesBuilder(
                positions: PerResourcePositionsService.makeFactory(fallbackMediaType: .xhtml)
            )
        )
    }

    /// The top of the chapter, for *Back to Top*.
    static var top: Locator? {
        AnyURL(string: pageHREF).map {
            Locator(href: $0, mediaType: .xhtml, locations: .init(progression: 0))
        }
    }

    /// The name a page is served under: "p/1.jpg".
    static func name(ofPage index: Int, _ page: ComicPage) -> String {
        "p/\(index + 1).\(page.mediaType.split(separator: "/").last ?? "image")"
    }

    /// The pictures one under another, each as wide as the screen. Their sizes are given, so the page has its full
    /// height before they load and the reading position doesn't move; they load as they come near (`loading="lazy"`).
    /// The styles are inline and `!important` because Readium's style sheets narrow the page and shrink pictures.
    static func html(_ pages: [ComicPage]) -> String {
        let body = [
            "margin: 0", "padding: 0", "max-width: none", "width: 100%", "background: #000",
        ]
        let image = [
            "display: block", "width: 100%", "height: auto", "max-width: none", "max-height: none", "margin: 0",
            "padding: 0", "border: 0",
        ]
        let style = { (rules: [String]) in rules.map { "\($0) !important;" }.joined(separator: " ") }
        let images = pages.enumerated().map { index, page in
            """
            <img src="\(name(ofPage: index, page))" width="\(page.width)" height="\(page.height)" loading="lazy" \
            alt="Page \(index + 1) of \(pages.count)" style="\(style(image))"/>
            """
        }
        return """
            <?xml version="1.0" encoding="UTF-8"?>
            <html xmlns="http://www.w3.org/1999/xhtml">
            <head><title>Chapter</title></head>
            <body style="\(style(body))">
            \(images.joined(separator: "\n"))
            </body>
            </html>
            """
    }
}

/// Serves the chapter's HTML and its pictures, which are read from the archive one at a time as WebKit asks for them.
private struct ComicContainer: Container {
    let sourceURL: AbsoluteURL? = nil
    let entries: Set<AnyURL>
    /// The pages' names, in order.
    let names: [String]
    private let html: String
    private let pages: [String: ComicPage]
    private let archive: ComicArchive

    init(pages: [ComicPage], archive: ComicArchive) {
        names = pages.enumerated().map { ComicPublication.name(ofPage: $0, $1) }
        entries = Set((names + [ComicPublication.pageHREF]).compactMap { AnyURL(string: $0) })
        html = ComicPublication.html(pages)
        self.pages = Dictionary(zip(names, pages), uniquingKeysWith: { first, _ in first })
        self.archive = archive
    }

    subscript(url: any URLConvertible) -> Resource? {
        let name = url.anyURL.string
        if name == ComicPublication.pageHREF { return DataResource(string: html) }
        guard let page = pages[name] else { return nil }
        let archive = archive
        return DataResource {
            do {
                return .success(try await archive.data(for: page))
            } catch {
                return .failure(.decoding(error))
            }
        }
    }
}
