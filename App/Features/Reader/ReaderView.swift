import BookStorage
import Core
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

/// The reader (action plan P5.1–P5.7, docs/READER.md): opens the downloaded book with Readium at its saved
/// location, saves the location as the reader moves, and explains a book it can't open. A tap shows or hides the
/// chrome (the top bar with *Library*, the "Aa" drawer, bookmarks, and contents; the bottom bar with the progress
/// slider); a page turn only turns the page, and hides the chrome if it's showing.
struct ReaderView: View {
    let book: Book
    @Environment(\.appEnvironment) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage(OrientationLock.storageKey) private var orientation = OrientationLock.automatic
    @State private var model: ReaderModel?
    @State private var drawer: ReaderDrawer?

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
                    if isReading, let model {
                        ToolbarItemGroup(placement: .primaryAction) {
                            Button("Text and Layout", systemImage: "textformat.size") { drawer = .settings }
                            let marked = model.bookmarkOnPage != nil
                            Button(
                                marked ? LocalizedStringKey("Remove Bookmark") : "Add Bookmark",
                                systemImage: marked ? "bookmark.fill" : "bookmark"
                            ) {
                                Task { await model.toggleBookmark() }
                            }
                            Button("Bookmarks", systemImage: "bookmark.circle") { drawer = .bookmarks }
                            Button("Contents", systemImage: "list.bullet.indent") { drawer = .contents }
                        }
                    }
                }
                .sheet(item: $drawer) { drawer in
                    Group {
                        switch drawer {
                        case .settings:
                            if let preferences = model?.preferences { ReaderSettingsSheet(model: preferences) }
                        case .bookmarks:
                            if let model { ReaderBookmarksSheet(model: model) }
                        case .contents:
                            if let model { ReaderContentsSheet(model: model) }
                        }
                    }
                    // Half height shows the book change as you edit; at accessibility text sizes it would show
                    // only a row or two, so the drawers open at full height.
                    .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large])
                    // Opaque: see-through, the text's contrast would depend on the page behind it.
                    .presentationBackground(SwiftUI.Color(uiColor: .systemGroupedBackground))
                }
                .alert(
                    "Couldn't Save the Bookmark",
                    isPresented: Binding(
                        get: { model?.bookmarkFailed == true },
                        set: { if !$0 { model?.bookmarkFailed = false } }
                    )
                ) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text("Try again.")
                }
                // No title while reading: beside the five buttons it would be cut to a word or two (and the
                // audit flags it as clipped). The library row, and the contents' current chapter, say where you are.
                .navigationTitle("")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar(chromeVisible ? .visible : .hidden, for: .navigationBar)
        }
        .statusBarHidden(!chromeVisible)
        .animation(.easeInOut(duration: 0.2), value: chromeVisible)
        // A full-screen cover doesn't always take the tab view's tint.
        .accessibleTint()
        // The reader's controls use the system colours, whatever Settings › Appearance has chosen for the library
        // (it still makes them light or dark): the book has a page colour of its own.
        .foregroundStyle(SwiftUI.Color.primary)
        .environment(\.appPalette, nil)
        .task {
            guard model == nil, let environment else { return }
            let model = ReaderModel(book: book, environment: environment)
            self.model = model
            await model.load()
        }
        // The orientation lock applies only while the reader is open (P5.4).
        .onAppear { OrientationController.apply(orientation) }
        .onDisappear {
            OrientationController.apply(.automatic)
            model?.stop()
        }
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
            ReaderContainerView(navigator: navigator) { [weak model] in model?.bookDragged() }
                // A new navigator (see `ReaderModel.firstPageTimedOut`) gets a new container.
                .id(ObjectIdentifier(navigator))
                .ignoresSafeArea()
                .accessibilityIdentifier("reader-content")
                .accessibilityAction(named: chromeVisible ? "Hide Controls" : "Show Controls") {
                    model?.toggleChrome()
                }
                .overlay(alignment: .bottom) {
                    if chromeVisible, let model {
                        ReaderProgressBar(model: model)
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

/// The reader's drawers: text and layout (P5.3–P5.4), bookmarks (P5.5), and contents (P5.6).
enum ReaderDrawer: String, Identifiable {
    case settings, bookmarks, contents

    var id: Self { self }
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
    /// The book's bookmarks, in reading order (P5.5).
    private(set) var bookmarks: [Bookmark] = []
    /// Saving or deleting a bookmark failed; the reader says so.
    var bookmarkFailed = false
    /// The book's table of contents, flattened (P5.6).
    private(set) var contents: [ContentsEntry] = []
    /// The contents entry for the page on screen.
    private(set) var currentChapterID: ContentsEntry.ID?
    /// The part of the book on screen, as total progression, to tell whether a bookmark is on this page.
    private(set) var visibleProgression: ClosedRange<Double>?
    let book: Book
    private let files: BookFileStore
    private let bookmarkStore: any BookmarkRepository
    private var bookmarkObservation: Task<Void, Never>?
    /// The book's spine and positions, read once as it opens, for the contents and the progress slider (P5.7).
    private var spine = SpineIndex([])
    private var positions: [Locator] = []
    /// The book reads right to left (its spine's `page-progression-direction`, or its language), so the progress
    /// slider runs that way too, as the pages do (P5.8).
    private(set) var readsRightToLeft = false
    /// The reader dragged the book since the last page turn or tap, so the next page turn is theirs and hides the
    /// bars. Readium also reports a location again after a jump or as a page finishes laying out, sometimes seconds
    /// later; those aren't page turns, and hiding the bars for them would take the slider away mid-use (P5.8).
    private var dragTurnsPage = false
    private let delegate: ReaderNavigatorDelegate
    /// Arrow and space keys turn pages; taps never do, so every tap only toggles the chrome.
    private var keyboard: DirectionalNavigationAdapter?
    /// The open book and where it opened, kept to make the navigator again if its first page never shows.
    private var publication: Publication?
    private var openedAt: Locator?
    /// Waits for the first page (`firstPageTimedOut`).
    private var firstPageWatch: Task<Void, Never>?
    private var firstPageShown = false
    private var navigatorRemade = false
    /// Long enough for a long book's first chapter on a slow device; the first page normally shows within seconds.
    private static let firstPageTimeout = Duration.seconds(15)
    /// The "Aa" drawer's settings, once the book is open.
    private(set) var preferences: ReaderPreferencesModel?

    init(book: Book, environment: AppEnvironment) {
        self.book = book
        self.files = environment.files
        self.bookmarkStore = environment.repositories.bookmarks
        self.progression = book.progression
        let saver = ReadingPositionSaver(bookId: book.id, positions: environment.repositories.readingPositions)
        self.delegate = ReaderNavigatorDelegate(saver: saver, progression: book.progression)
        #if DEBUG
            ReaderLifetimes.track(self, as: .model)
        #endif
    }

    /// A tap in the book. It can come from the book's own script (audit F2-A2), which is harmless: it only shows
    /// or hides the bars.
    func toggleChrome() {
        dragTurnsPage = false
        chromeVisible.toggle()
    }

    /// The reader started dragging the book (`ReaderDragObserver`), which turns the page if it goes far enough.
    func bookDragged() {
        dragTurnsPage = true
    }

    /// The location moved to another page. The bars hide if the reader's drag turned it; a jump, or Readium
    /// reporting the page again, leaves them as they are.
    private func pageTurned(progression: Double) {
        self.progression = progression
        guard dragTurnsPage else { return }
        dragTurnsPage = false
        chromeVisible = false
    }

    /// Every location reported, including the first: what's on screen and which chapter it's in.
    private func locationChanged(_ locator: Locator, visible: ClosedRange<Double>?) {
        firstPageShown = true
        firstPageWatch?.cancel()
        let total = locator.locations.totalProgression ?? progression
        progression = total
        visibleProgression = visible ?? total...total
        currentChapterID = ContentsEntry.current(in: contents, readingOrderIndex: readingOrderIndex(of: locator))
    }

    private var navigator: EPUBNavigatorViewController? {
        if case .ready(let navigator) = state { navigator } else { nil }
    }

    private func readingOrderIndex(of locator: Locator) -> Int? {
        spine.index(of: locator.href)
    }

    /// Stops watching the bookmarks, as the reader closes.
    func stop() {
        bookmarkObservation?.cancel()
        bookmarkObservation = nil
        firstPageWatch?.cancel()
        firstPageWatch = nil
    }

    // MARK: Bookmarks (P5.5)

    /// The bookmark on the page on screen, if there is one.
    var bookmarkOnPage: Bookmark? {
        guard let visibleProgression else { return nil }
        return bookmarks.first { Self.isOnPage($0.progression, visible: visibleProgression) }
    }

    /// Whether a bookmark's progression falls on the page showing `visible` (its top included, the next page's
    /// top not, except at the end of the book).
    static func isOnPage(_ progression: Double, visible: ClosedRange<Double>) -> Bool {
        let tolerance = 0.000_5
        if visible.upperBound - visible.lowerBound < tolerance {
            return abs(progression - visible.lowerBound) < tolerance
        }
        return progression >= visible.lowerBound - tolerance
            && (progression < visible.upperBound || visible.upperBound >= 1)
    }

    /// Bookmarks the page on screen, or removes its bookmark.
    func toggleBookmark() async {
        if let existing = bookmarkOnPage {
            await deleteBookmarks([existing.id])
            return
        }
        guard let navigator, let locator = navigator.currentLocation, let json = try? locator.jsonString() else {
            return
        }
        // The snippet comes from the book's page, so it's untrusted text: tidied, cut short, shown verbatim.
        let visible = await navigator.firstVisibleElementLocator()
        let snippet = TextSnippet.make(
            visible?.text.highlight ?? visible?.text.after,
            maxLength: Bookmark.maxSnippetLength
        )
        let bookmark = Bookmark(
            bookId: book.id,
            locatorJSON: json,
            chapterTitle: chapterTitle(for: locator),
            progression: locator.locations.totalProgression ?? progression,
            textSnippet: snippet
        )
        do {
            try await bookmarkStore.addBookmark(bookmark)
        } catch {
            bookmarkFailed = true
        }
    }

    func deleteBookmarks(_ ids: [Bookmark.ID]) async {
        do {
            for id in ids { try await bookmarkStore.deleteBookmark(id: id) }
        } catch {
            bookmarkFailed = true
        }
    }

    func go(to bookmark: Bookmark) async {
        guard let navigator, let locator = Self.locator(fromJSON: bookmark.locatorJSON) else { return }
        hideChromeForJump()
        await navigator.go(to: locator)
    }

    /// A jump from a drawer hides the bars as it starts, so the page shows whole, and not later, when Readium
    /// reports the move, by which time the reader may have shown them again.
    private func hideChromeForJump() {
        dragTurnsPage = false
        chromeVisible = false
    }

    private func observeBookmarks() {
        let stream = bookmarkStore.observeBookmarks(forBook: book.id)
        bookmarkObservation = Task { [weak self] in
            do {
                for try await bookmarks in stream {
                    guard let self else { return }
                    self.bookmarks = bookmarks
                }
            } catch {
                // The list stays as it was; the next open tries again.
            }
        }
    }

    // MARK: Contents (P5.6) and progress (P5.7)

    func go(to entry: ContentsEntry) async {
        guard let navigator else { return }
        hideChromeForJump()
        await navigator.go(to: entry.link)
    }

    /// The title of the chapter the page on screen is in.
    var currentChapterTitle: String? {
        currentChapterID.map { contents[$0].title }
    }

    /// The chapter a location is in: its contents entry's title, or the title Readium gives it.
    func chapterTitle(for locator: Locator) -> String? {
        if let id = ContentsEntry.current(in: contents, readingOrderIndex: readingOrderIndex(of: locator)) {
            return contents[id].title
        }
        return TextSnippet.make(locator.title, maxLength: ContentsEntry.maxTitleLength)
    }

    /// The chapter at a point the progress slider is dragged to.
    func chapterTitle(atProgression value: Double) -> String? {
        ReaderPositions.locator(in: positions, atProgression: value).flatMap { chapterTitle(for: $0) }
    }

    /// Whether the slider can move through the book: a book without positions can't be located by progression.
    var canJump: Bool {
        !positions.isEmpty
    }

    /// Moves to a point in the book, from the progress slider. The bars stay up so the reader sees where they are.
    /// The slider shows the target at once, rather than waiting for the move: loading another chapter can take a
    /// while, and Readium's `go(to:)` doesn't always return (P5.8). The next location report corrects it.
    func jump(toProgression value: Double) {
        guard let navigator, let target = ReaderPositions.locator(in: positions, atProgression: value) else { return }
        dragTurnsPage = false
        progression = target.locations.totalProgression ?? value
        Task { await navigator.go(to: target) }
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
        case .success(let opened):
            let publication = opened.publication
            contents = opened.contents
            spine = opened.spine
            positions = opened.positions
            let initialLocation = Self.locator(fromJSON: await delegate.saver.savedLocatorJSON())
            // The block must be ready before the navigator makes its first web view (A2.1).
            do {
                delegate.contentBlocker = try await BookContentBlocker.ruleList()
            } catch {
                state = .failed(.readerUnavailable)
                return
            }
            self.publication = publication
            openedAt = initialLocation
            do {
                try showNavigator(for: publication, at: initialLocation)
                observeBookmarks()
            } catch {
                state = .failed(publication.isRestricted ? .drmProtected : .unreadable)
            }
        }
    }

    /// Makes Readium's navigator for the book, at a location, and shows it.
    private func showNavigator(for publication: Publication, at location: Locator?) throws {
        // Opens with the saved text and layout settings, so the book isn't laid out twice.
        let saved = ReaderPreferenceStore.load()
        let navigator = try EPUBNavigatorViewController(
            publication: publication,
            initialLocation: location,
            config: .init(preferences: saved)
        )
        #if DEBUG
            ReaderLifetimes.track(navigator, as: .navigator)
        #endif
        if case .ready(let previous) = state { previous.delegate = nil }
        readsRightToLeft = navigator.presentation.readingProgression == .rtl
        preferences = ReaderPreferencesModel(navigator: navigator, preferences: saved)
        navigator.delegate = delegate
        delegate.onTap = { [weak self] in self?.toggleChrome() }
        delegate.onLocationChange = { [weak self] locator, visible in
            self?.locationChanged(locator, visible: visible)
        }
        delegate.onPageTurn = { [weak self] progression in self?.pageTurned(progression: progression) }
        let keyboard = DirectionalNavigationAdapter(
            pointerPolicy: .init(types: []),
            keyboardPolicy: .init(handleArrowKeys: true, handleSpaceKey: true)
        )
        keyboard.bind(to: navigator)
        self.keyboard = keyboard
        state = .ready(navigator)
        firstPageWatch?.cancel()
        firstPageWatch = Task { [weak self] in
            try? await Task.sleep(for: Self.firstPageTimeout)
            guard !Task.isCancelled else { return }
            self?.firstPageTimedOut()
        }
    }

    /// Readium shows a spinner until a page's web view says it has loaded. If the web view's process stops while the
    /// book first opens, Readium doesn't reload it (its reload waits for the first page), and the spinner never
    /// stops; CI saw this about once in 40 opens (P5.8). So if no page shows in time, the navigator is made again,
    /// once.
    private func firstPageTimedOut() {
        guard !firstPageShown, !navigatorRemade, let publication else { return }
        navigatorRemade = true
        try? showNavigator(for: publication, at: openedAt)
    }

    /// Saves the latest location now.
    func flush() async {
        await delegate.flush()
    }

    /// A publication Readium opened, with what the reader needs from it, read here (off the main actor, where the
    /// non-Sendable publication can be used) rather than later.
    struct OpenedPublication {
        let publication: Publication
        let contents: [ContentsEntry]
        let spine: SpineIndex
        let positions: [Locator]
    }

    /// Checks the file for DRM and damage (every EPUB is untrusted), then opens it with Readium. Only the local
    /// file is read: the HTTP client is required by Readium's API but never used for a `file:` URL.
    nonisolated private static func openPublication(
        at url: URL
    ) async -> sending Result<OpenedPublication, ReaderFailure> {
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
            guard !publication.isRestricted else { return .failure(.drmProtected) }
            #if DEBUG
                ReaderLifetimes.track(publication, as: .publication)
            #endif
            let spine = SpineIndex(publication.readingOrder)
            let toc = (try? await publication.tableOfContents().get()) ?? []
            let positions = (try? await publication.positionsByReadingOrder().get())?.flatMap { $0 } ?? []
            return .success(
                OpenedPublication(
                    publication: publication,
                    contents: ContentsEntry.flatten(toc, spine: spine),
                    spine: spine,
                    positions: positions
                )
            )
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
    /// Every location reported, with the part of the book on screen (total progression), if Readium knows it.
    var onLocationChange: ((Locator, ClosedRange<Double>?) -> Void)?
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
        onLocationChange?(locator, (navigator as? EPUBNavigatorViewController)?.viewport?.progression)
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

/// Hosts Readium's EPUB navigator in SwiftUI, and says when the reader drags the book.
struct ReaderContainerView: UIViewControllerRepresentable {
    let navigator: EPUBNavigatorViewController
    let onDrag: @MainActor () -> Void

    func makeCoordinator() -> ReaderDragObserver {
        ReaderDragObserver()
    }

    func makeUIViewController(context: Context) -> EPUBNavigatorViewController {
        context.coordinator.onDrag = onDrag
        context.coordinator.attach(to: navigator.view)
        return navigator
    }

    func updateUIViewController(_ uiViewController: EPUBNavigatorViewController, context: Context) {
        context.coordinator.onDrag = onDrag
    }
}

/// Watches for a drag on the book, which is how the reader turns a page with Readium's swipe, so a page turn can be
/// told from Readium reporting a location again. It recognizes alongside Readium's and the web view's own gestures,
/// and doesn't delay or cancel their touches.
@MainActor
final class ReaderDragObserver: NSObject, UIGestureRecognizerDelegate {
    var onDrag: (@MainActor () -> Void)?

    func attach(to view: UIView) {
        let drag = UIPanGestureRecognizer(target: self, action: #selector(dragged(_:)))
        drag.cancelsTouchesInView = false
        drag.delaysTouchesEnded = false
        drag.delegate = self
        view.addGestureRecognizer(drag)
    }

    @objc private func dragged(_ recognizer: UIPanGestureRecognizer) {
        if recognizer.state == .began { onDrag?() }
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }
}
