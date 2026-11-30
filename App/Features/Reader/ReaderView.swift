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

/// The reader (action plan P5.1–P5.2, docs/READER.md): opens the downloaded book with Readium at its saved
/// location, saves the location as the reader moves, and explains a book it can't open. A tap shows or hides the
/// chrome (the top bar with *Library*, and the bottom bar with the progress); a page turn only turns the page, and
/// hides the chrome if it's showing. Drawers come in P5.3–P5.7.
struct ReaderView: View {
    let book: Book
    @Environment(\.appEnvironment) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage(OrientationLock.storageKey) private var orientation = OrientationLock.automatic
    @State private var model: ReaderModel?
    @State private var showingSettings = false

    var body: some View {
        NavigationStack {
            content
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        // Icons: text in the navigation bar doesn't grow with Dynamic Type, which the audit flags.
                        if isReading {
                            Button("Library", systemImage: "chevron.backward") { Task { await close() } }
                        } else {
                            Button("Close", systemImage: "xmark") { Task { await close() } }
                        }
                    }
                    if isReading {
                        ToolbarItem(placement: .primaryAction) {
                            Button("Text and Layout", systemImage: "textformat.size") { showingSettings = true }
                        }
                    }
                }
                .sheet(isPresented: $showingSettings) {
                    if let preferences = model?.preferences {
                        // Half height shows the book change as you edit; at accessibility text sizes it would show
                        // only a row or two, so the drawer opens at full height.
                        ReaderSettingsSheet(model: preferences)
                            .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large])
                            // Opaque: see-through, the text's contrast would depend on the page behind it.
                            .presentationBackground(SwiftUI.Color(uiColor: .systemGroupedBackground))
                    }
                }
                .navigationTitle(isReading ? book.title : "")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar(chromeVisible ? .visible : .hidden, for: .navigationBar)
        }
        .statusBarHidden(!chromeVisible)
        .animation(.easeInOut(duration: 0.2), value: chromeVisible)
        // A full-screen cover doesn't always take the tab view's tint.
        .tint(.accessibleAccent)
        .task {
            guard model == nil, let environment else { return }
            let model = ReaderModel(book: book, environment: environment)
            self.model = model
            await model.load()
        }
        // The orientation lock applies only while the reader is open (P5.4).
        .onAppear { OrientationController.apply(orientation) }
        .onDisappear { OrientationController.apply(.automatic) }
        .onChange(of: scenePhase) { _, phase in
            guard phase != .active, let model else { return }
            // The app may be suspended right after this, so ask for time to finish the save (audit F2-C2).
            let assertion = BackgroundTaskAssertion(name: "Save reading position")
            Task {
                await model.flush()
                assertion.end()
            }
        }
    }

    private var isReading: Bool {
        if case .ready = model?.state { true } else { false }
    }

    /// The chrome shows while the book opens or can't be read, so *Close* is always there.
    private var chromeVisible: Bool {
        !isReading || model?.chromeVisible == true
    }

    @ViewBuilder private var content: some View {
        switch model?.state ?? .loading {
        case .loading:
            ProgressView("Opening…")
        case .ready(let navigator):
            // Under the bars rather than beside them, so showing or hiding them never re-lays out the book.
            ReaderContainerView(navigator: navigator)
                .ignoresSafeArea()
                .accessibilityIdentifier("reader-content")
                .accessibilityAction(named: chromeVisible ? "Hide Controls" : "Show Controls") {
                    model?.toggleChrome()
                }
                .overlay(alignment: .bottom) {
                    if chromeVisible, let model {
                        ReaderBottomBar(progression: model.progression)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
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

/// The bottom bar: how far through the book the reader is. The draggable slider comes with P5.7.
struct ReaderBottomBar: View {
    let progression: Double

    var body: some View {
        let percent = progression.formatted(.percent.precision(.fractionLength(0)))
        Text(percent)
            .font(.footnote)
            .monospacedDigit()
            .foregroundStyle(.secondaryText)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(.bar)
            .accessibilityLabel(Text("\(percent) read"))
            .accessibilityIdentifier("reader-progress")
    }
}

/// Asks iOS for time to finish work as the app leaves the foreground, and gives it back when the work is done or
/// the time runs out.
@MainActor
final class BackgroundTaskAssertion {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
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
    /// The top and bottom bars. Shown when the book opens, so the way back is visible.
    private(set) var chromeVisible = true
    /// How far through the book (0…1), for the bottom bar.
    private(set) var progression: Double
    let book: Book
    private let files: BookFileStore
    private let delegate: ReaderNavigatorDelegate
    /// Arrow and space keys turn pages; taps never do, so every tap only toggles the chrome.
    private var keyboard: DirectionalNavigationAdapter?
    /// The "Aa" drawer's settings, once the book is open.
    private(set) var preferences: ReaderPreferencesModel?

    init(book: Book, environment: AppEnvironment) {
        self.book = book
        self.files = environment.files
        self.progression = book.progression
        let saver = ReadingPositionSaver(bookId: book.id, positions: environment.repositories.readingPositions)
        self.delegate = ReaderNavigatorDelegate(saver: saver, progression: book.progression)
    }

    /// A tap in the book. It can come from the book's own script (audit F2-A2), which is harmless: it only shows
    /// or hides the bars.
    func toggleChrome() {
        chromeVisible.toggle()
    }

    /// The reader moved to another page, by a swipe, a key, or a link. The bars hide if they're showing.
    private func pageTurned(progression: Double) {
        self.progression = progression
        chromeVisible = false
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
                // Opens with the saved text and layout settings, so the book isn't laid out twice.
                let saved = ReaderPreferenceStore.load()
                let navigator = try EPUBNavigatorViewController(
                    publication: publication,
                    initialLocation: initialLocation,
                    config: .init(preferences: saved)
                )
                preferences = ReaderPreferencesModel(navigator: navigator, preferences: saved)
                navigator.delegate = delegate
                delegate.onTap = { [weak self] in self?.toggleChrome() }
                delegate.onPageTurn = { [weak self] progression in self?.pageTurned(progression: progression) }
                let keyboard = DirectionalNavigationAdapter(
                    pointerPolicy: .init(types: []),
                    keyboardPolicy: .init(handleArrowKeys: true, handleSpaceKey: true)
                )
                keyboard.bind(to: navigator)
                self.keyboard = keyboard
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
    /// A tap in the book's content that wasn't on a link.
    var onTap: (() -> Void)?
    /// The location moved to another page (not the location reported as the book opens), with the progression.
    var onPageTurn: ((Double) -> Void)?
    /// The last location reported, to tell a page turn from the same page reported again.
    private var lastLocation: (href: String, progression: Double?)?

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
        if let total = locator.locations.totalProgression { progression = total }
        let location = (href: locator.href.string, progression: locator.locations.progression)
        if let last = lastLocation, last.href != location.href || last.progression != location.progression {
            onPageTurn?(progression)
        }
        lastLocation = location
        guard let json = try? locator.jsonString() else { return }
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

    /// Readium hands taps on links to the link callbacks instead, so a link doesn't toggle the chrome.
    func navigator(_ navigator: any VisualNavigator, didTapAt point: CGPoint) {
        onTap?()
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
