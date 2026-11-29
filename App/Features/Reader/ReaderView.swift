import BookStorage
import EPUBMetadata
import LibraryServices
import Persistence
import ReadiumNavigator
import ReadiumShared
import ReadiumStreamer
import SafariServices
import SwiftUI
import UIKit
import WebKit

/// The reader (action plan P5.1, docs/READER.md): opens the downloaded book with Readium at its saved location,
/// saves the location as the reader moves, and explains a book it can't open. Chrome and drawers come in P5.2–P5.7;
/// until then a Close button is always shown.
struct ReaderView: View {
    let book: Book
    @Environment(\.appEnvironment) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: ReaderModel?

    var body: some View {
        NavigationStack {
            content
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        // An icon: text in the navigation bar doesn't grow with Dynamic Type, which the audit flags.
                        Button("Close", systemImage: "xmark") { Task { await close() } }
                    }
                }
                .navigationBarTitleDisplayMode(.inline)
        }
        // A full-screen cover doesn't always take the tab view's tint.
        .tint(.accessibleAccent)
        .task {
            guard model == nil, let environment else { return }
            let model = ReaderModel(book: book, environment: environment)
            self.model = model
            await model.load()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { Task { await model?.flush() } }
        }
    }

    @ViewBuilder private var content: some View {
        switch model?.state ?? .loading {
        case .loading:
            ProgressView("Opening…")
        case .ready(let navigator):
            ReaderContainerView(navigator: navigator)
                .ignoresSafeArea(edges: .bottom)
                .accessibilityIdentifier("reader-content")
        case .failed(let failure):
            ContentUnavailableView {
                Label(failure.title, systemImage: failure.systemImage)
            } description: {
                Text(failure.message(title: book.title)).foregroundStyle(.secondaryText)
            }
        }
    }

    /// Saves where the reader is, then goes back to the library.
    private func close() async {
        await model?.flush()
        dismiss()
    }
}

/// Why the reader couldn't open a book.
enum ReaderFailure: Error, Equatable {
    case drmProtected
    case unreadable
    case fileMissing
    /// The content blocker that keeps the book offline couldn't be set up, so the book isn't shown.
    case readerUnavailable

    var title: LocalizedStringKey {
        switch self {
        case .drmProtected: "Protected Book"
        case .unreadable, .readerUnavailable: "Can't Open Book"
        case .fileMissing: "Book File Missing"
        }
    }

    var systemImage: String {
        switch self {
        case .drmProtected: "lock"
        case .unreadable, .fileMissing, .readerUnavailable: "exclamationmark.triangle"
        }
    }

    func message(title: String) -> String {
        switch self {
        case .drmProtected:
            String(localized: "“\(title)” is DRM-protected and can't be opened.")
        case .unreadable:
            String(localized: "“\(title)” is damaged or isn't an EPUB, so it can't be opened.")
        case .fileMissing:
            String(localized: "The file for “\(title)” is no longer on this iPhone.")
        case .readerUnavailable:
            String(localized: "The reader couldn't start. Close it and try again.")
        }
    }
}

/// Opens one book and keeps its navigator and position saver for the reader's lifetime.
@MainActor @Observable
final class ReaderModel {
    enum State {
        case loading
        case ready(EPUBNavigatorViewController)
        case failed(ReaderFailure)
    }

    private(set) var state = State.loading
    let book: Book
    private let files: BookFileStore
    private let delegate: ReaderNavigatorDelegate

    init(book: Book, environment: AppEnvironment) {
        self.book = book
        self.files = environment.files
        let saver = ReadingPositionSaver(bookId: book.id, positions: environment.repositories.readingPositions)
        self.delegate = ReaderNavigatorDelegate(saver: saver, progression: book.progression)
    }

    func load() async {
        guard let path = book.localFilePath else {
            state = .failed(.fileMissing)
            return
        }
        let url = files.url(forBookPath: path)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            state = .failed(.fileMissing)
            return
        }
        switch await Self.openPublication(at: url) {
        case .failure(let failure):
            state = .failed(failure)
        case .success(let publication):
            let initialLocation = Self.locator(fromJSON: await delegate.saver.savedLocatorJSON())
            // The block must be ready before the navigator makes its first web view (A2.1).
            do {
                delegate.contentBlocker = try await BookContentBlocker.ruleList()
            } catch {
                state = .failed(.readerUnavailable)
                return
            }
            do {
                let navigator = try EPUBNavigatorViewController(
                    publication: publication,
                    initialLocation: initialLocation
                )
                navigator.delegate = delegate
                state = .ready(navigator)
            } catch {
                state = .failed(publication.isRestricted ? .drmProtected : .unreadable)
            }
        }
    }

    /// Saves the latest location now.
    func flush() async {
        await delegate.flush()
    }

    /// Checks the file for DRM and damage (every EPUB is untrusted), then opens it with Readium. Only the local
    /// file is read: the HTTP client is required by Readium's API but never used for a `file:` URL.
    nonisolated private static func openPublication(at url: URL) async -> sending Result<Publication, ReaderFailure> {
        switch await EPUBReadability.check(fileAt: url) {
        case .drmProtected: return .failure(.drmProtected)
        case .unreadable: return .failure(.unreadable)
        case .readable: break
        }
        guard let fileURL = FileURL(url: url) else { return .failure(.unreadable) }
        let retriever = AssetRetriever(httpClient: DefaultHTTPClient(configuration: .ephemeral))
        guard case .success(let asset) = await retriever.retrieve(url: fileURL) else {
            return .failure(.unreadable)
        }
        let opener = PublicationOpener(parser: EPUBParser())
        switch await opener.open(asset: asset, allowUserInteraction: false) {
        case .success(let publication):
            return publication.isRestricted ? .failure(.drmProtected) : .success(publication)
        case .failure:
            return .failure(.unreadable)
        }
    }

    /// The saved `Locator`, or nil (start of the book) if there's none or it can't be read.
    static func locator(fromJSON json: String?) -> Locator? {
        guard let json, let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) else { return nil }
        return try? Locator(json: JSONValue(object))
    }
}

/// Receives the navigator's callbacks: keeps each web view offline (`BookContentBlocker`), saves each new location
/// (debounced by `ReadingPositionSaver`), and opens web links from the book in Safari View Controller.
@MainActor
final class ReaderNavigatorDelegate: NSObject, EPUBNavigatorDelegate {
    let saver: ReadingPositionSaver
    /// The last known progression, kept when a locator has none.
    private var progression: Double
    /// The latest hand-off to the saver: each waits for the one before, so saves stay in order.
    private var lastUpdate: Task<Void, Never>?
    /// Added to every web view the navigator creates. Set before the navigator is.
    var contentBlocker: WKContentRuleList?

    init(saver: ReadingPositionSaver, progression: Double) {
        self.saver = saver
        self.progression = progression
    }

    /// Called for each spread's web view as Readium creates it, before anything the page references can load.
    func navigator(
        _ navigator: EPUBNavigatorViewController,
        setupUserScripts userContentController: WKUserContentController
    ) {
        if let contentBlocker { userContentController.add(contentBlocker) }
    }

    func navigator(_ navigator: any Navigator, locationDidChange locator: Locator) {
        guard let json = try? locator.jsonString() else { return }
        if let total = locator.locations.totalProgression { progression = total }
        let progression = progression
        let saver = saver
        let previous = lastUpdate
        lastUpdate = Task {
            await previous?.value
            await saver.update(locatorJSON: json, progression: progression)
        }
    }

    func flush() async {
        await lastUpdate?.value
        await saver.flush()
    }

    func navigator(_ navigator: any Navigator, presentError error: NavigatorError) {
        // Nothing to show yet: errors that stop reading surface when the book opens.
    }

    /// Only web links open, and only in Safari View Controller, so a book can't launch other apps or schemes.
    func navigator(_ navigator: any Navigator, presentExternalURL url: URL) {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
            let presenter = navigator as? UIViewController
        else { return }
        presenter.present(SFSafariViewController(url: url), animated: true)
    }
}

/// Hosts Readium's EPUB navigator in SwiftUI.
struct ReaderContainerView: UIViewControllerRepresentable {
    let navigator: EPUBNavigatorViewController

    func makeUIViewController(context: Context) -> EPUBNavigatorViewController {
        navigator
    }

    func updateUIViewController(_ uiViewController: EPUBNavigatorViewController, context: Context) {}
}
