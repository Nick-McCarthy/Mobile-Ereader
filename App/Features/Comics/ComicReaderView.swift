import BookStorage
import Core
import EPUBMetadata
import LibraryServices
import Persistence
import ReadiumNavigator
import ReadiumShared
import SwiftUI
import UIKit

/// The chapter viewer (P7): a chapter's pictures in one long scroll, shown by Readium. The bar at the top has the way
/// back and the menu of chapters; the one at the bottom has *Back to Top*. Scrolling hides them, and a tap, or reaching
/// the end, shows them. See docs/COMICS.md#screens.
struct ComicReaderView: View {
    let comicId: Comic.ID
    /// The chapter to open first; the menu can move to others.
    let chapter: ComicChapter
    @Environment(\.appEnvironment) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(OrientationLock.storageKey) private var orientation = OrientationLock.automatic
    @State private var model: ComicReaderModel?

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) {
                if barsVisible {
                    topBar.transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .overlay(alignment: .bottom) {
                if barsVisible, isReading {
                    bottomBar.transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .statusBarHidden(!barsVisible)
            .animation(.easeInOut(duration: 0.2), value: barsVisible)
            // As in the book reader: the controls use the system colours, whatever the app's appearance.
            .accessibleTint()
            .foregroundStyle(SwiftUI.Color.primary)
            .environment(\.appPalette, nil)
            .task {
                guard model == nil, let environment else { return }
                let model = ComicReaderModel(comicId: comicId, chapter: chapter, environment: environment)
                self.model = model
                model.start()
            }
            .onAppear { OrientationController.apply(orientation) }
            .onDisappear {
                OrientationController.apply(.automatic)
                model?.stop()
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase != .active, let model else { return }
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

    /// Shown while the chapter opens or can't be read, so the way back is always there.
    private var barsVisible: Bool {
        !isReading || model?.barsVisible == true
    }

    @ViewBuilder private var content: some View {
        switch model?.state ?? .loading {
        case .loading:
            VStack(spacing: 12) {
                if let progress = model?.downloadProgress {
                    ProgressView(value: progress).frame(maxWidth: 200)
                    Text("Downloading…")
                } else {
                    ProgressView()
                    Text("Opening…")
                }
            }
            .foregroundStyle(.secondaryText)
        case .ready(let navigator):
            // Under the bars, so showing or hiding them never moves the page.
            ReaderContainerView(navigator: navigator) { [weak model] in model?.dragged() }
                .id(ObjectIdentifier(navigator))
                .ignoresSafeArea()
                .accessibilityIdentifier("comic-content")
                .accessibilityAction(named: barsVisible ? "Hide Controls" : "Show Controls") {
                    model?.toggleBars()
                }
        case .failed(let title, let message):
            EmptyStateView(title, systemImage: "exclamationmark.triangle", description: "\(message)") {
                Button("Try Again") { model?.retry() }
            }
            // Below the bar.
            .padding(.top, 60)
        }
    }

    private var topBar: some View {
        HStack(spacing: 4) {
            Button {
                Task {
                    await model?.leaveChapter()
                    dismiss()
                }
            } label: {
                Image(systemName: "chevron.backward")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Back to Chapters")
            if let model {
                Menu {
                    Picker(
                        "Chapter",
                        selection: Binding(get: { model.chapter.id }, set: { model.open(chapterId: $0) })
                    ) {
                        ForEach(model.chapters) { Text(verbatim: $0.title).tag($0.id) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(verbatim: model.chapter.title)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Image(systemName: "chevron.down").font(.footnote.weight(.semibold))
                    }
                    .font(.headline)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Chapter")
                .accessibilityValue(model.chapter.title)
                .accessibilityIdentifier("chapter-menu")
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        // Opaque: see-through, the text's contrast would depend on the picture behind it.
        .background(SwiftUI.Color(uiColor: .systemBackground))
    }

    private var bottomBar: some View {
        Button {
            model?.backToTop()
        } label: {
            Label("Back to Top", systemImage: "arrow.up.to.line")
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .padding(.vertical, 4)
        .background(SwiftUI.Color(uiColor: .systemBackground))
    }
}

/// Opens a comic's chapters one at a time, downloading each if needed, and keeps the open one's navigator.
@MainActor @Observable
final class ComicReaderModel {
    enum State {
        case loading
        case ready(EPUBNavigatorViewController)
        case failed(title: LocalizedStringKey, message: String)
    }

    private(set) var state = State.loading
    /// The chapter open, or being opened.
    private(set) var chapter: ComicChapter
    /// Every chapter of the comic, for the menu.
    private(set) var chapters: [ComicChapter]
    private(set) var barsVisible = true
    /// While the chapter downloads.
    private(set) var downloadProgress: Double?

    private let comicId: Comic.ID
    private let comics: any ComicRepository
    private let downloads: ComicDownloadManager
    private let files: BookFileStore
    /// The open chapter's id, and what saves the place in it.
    private var current: (chapterId: ComicChapter.ID, delegate: ReaderNavigatorDelegate)?
    private var opening: Task<Void, Never>?
    private var observations: [Task<Void, Never>] = []
    /// The reader has scrolled since the last tap or *Back to Top*, so the bars follow the scrolling. Readium also
    /// reports a place again on its own, which mustn't hide them.
    private var isScrolling = false
    /// The reader has scrolled this chapter at all. The end showing as it opens doesn't mean it was read.
    private var hasScrolled = false
    private var isAtEnd = false
    private var firstPlaceReported = false

    /// See `ReaderModel.firstPageTimedOut`: rarely, a web view never shows its first page and has to be made again.
    private static let firstPageTimeout = Duration.seconds(15)

    init(comicId: Comic.ID, chapter: ComicChapter, environment: AppEnvironment) {
        self.comicId = comicId
        self.chapter = chapter
        chapters = [chapter]
        comics = environment.repositories.comics
        downloads = environment.comics.downloads
        files = environment.files
    }

    func start() {
        let details = comics.observeComic(id: comicId)
        let progress = downloads.observeProgress()
        observations = [
            Task { [weak self] in
                do {
                    for try await detail in details {
                        guard let self else { return }
                        if let detail { self.chapters = detail.chapters }
                    }
                } catch {
                    // The menu stays as it was.
                }
            },
            Task { [weak self] in
                for await latest in progress {
                    guard let self else { return }
                    self.downloadProgress = latest[self.chapter.id]
                }
            },
        ]
        load(chapter)
    }

    /// The viewer closed: stops a chapter still downloading, and watching the list.
    func stop() {
        opening?.cancel()
        for observation in observations { observation.cancel() }
        observations = []
    }

    // MARK: Moving between chapters

    func open(chapterId: ComicChapter.ID) {
        guard chapterId != chapter.id, let next = chapters.first(where: { $0.id == chapterId }) else { return }
        load(next)
    }

    func retry() {
        load(chapter)
    }

    private func load(_ next: ComicChapter) {
        let previous = opening
        previous?.cancel()
        chapter = next
        detachNavigator()
        state = .loading
        downloadProgress = nil
        barsVisible = true
        opening = Task {
            await previous?.value
            await leaveChapter()
            guard !Task.isCancelled else { return }
            await show(next)
        }
    }

    /// Saves the place in the open chapter. One left at its end opens at its top next time.
    func leaveChapter() async {
        guard let leaving = current else { return }
        detachNavigator()
        let finished = isAtEnd && hasScrolled
        current = nil
        await leaving.delegate.flush()
        if finished { try? await comics.clearPosition(leaving.chapterId) }
    }

    /// A page still slowing down as it goes mustn't save its place over what leaving the chapter saves.
    private func detachNavigator() {
        if case .ready(let navigator) = state { navigator.delegate = nil }
    }

    func flush() async {
        await current?.delegate.flush()
    }

    private func show(_ listed: ComicChapter) async {
        do {
            let ready = try await downloads.readyToRead(listed.id)
            guard let path = ready.localFilePath else { throw BookOpenError.fileMissing }
            let archive = try await ComicArchive(fileAt: files.url(forBookPath: path))
            let pages = try await archive.pages()
            // The block must be ready before the navigator makes its web view.
            let contentBlocker = try await BookContentBlocker.ruleList()
            try Task.checkCancellation()

            let saver = ReadingPositionSaver(bookId: ready.id, positions: ChapterPositions(comics: comics))
            let delegate = ReaderNavigatorDelegate(saver: saver, progression: ready.progression)
            delegate.contentBlocker = contentBlocker
            delegate.onTap = { [weak self] in self?.toggleBars() }
            delegate.onLocationChange = { [weak self] _, visible in self?.placeChanged(visible: visible) }
            isScrolling = false
            hasScrolled = false
            isAtEnd = false
            firstPlaceReported = false

            let publication = ComicPublication.make(title: ready.title, pages: pages, archive: archive)
            let place = ReaderModel.locator(fromJSON: ready.locatorJSON)
            try showNavigator(for: publication, at: place, delegate: delegate)
            current = (ready.id, delegate)
            try? await comics.markOpened(ready.id, at: Date())

            try? await Task.sleep(for: Self.firstPageTimeout)
            if !Task.isCancelled, !firstPlaceReported {
                try showNavigator(for: publication, at: place, delegate: delegate)
            }
        } catch is CancellationError {
            return
        } catch let reason as BookOpenError {
            guard !Task.isCancelled else { return }
            let failure = ChapterOpenFailure(title: listed.title, reason: reason)
            state = .failed(title: failure.alertTitle, message: failure.message)
        } catch {
            guard !Task.isCancelled else { return }
            state = .failed(
                title: "Can't Open Chapter",
                message: String(localized: "“\(listed.title)” is damaged or isn't a CBZ file of pictures.")
            )
        }
    }

    private func showNavigator(
        for publication: Publication,
        at place: Locator?,
        delegate: ReaderNavigatorDelegate
    ) throws {
        // Edge to edge: only the safe areas are kept clear at the top and the end.
        let navigator = try EPUBNavigatorViewController(
            publication: publication,
            initialLocation: place,
            config: .init(
                preferences: EPUBPreferences(scroll: true, theme: .dark),
                disablePageTurnsWhileScrolling: true,
                contentInset: [.compact: (top: 0, bottom: 0), .regular: (top: 0, bottom: 0)]
            )
        )
        detachNavigator()
        navigator.delegate = delegate
        state = .ready(navigator)
    }

    // MARK: The bars

    func toggleBars() {
        isScrolling = false
        barsVisible.toggle()
    }

    /// The reader started dragging the page.
    func dragged() {
        isScrolling = true
        hasScrolled = true
        // A chapter that fits the screen doesn't move, so no new place follows.
        if isAtEnd { markRead() }
    }

    private func placeChanged(visible: ClosedRange<Double>?) {
        firstPlaceReported = true
        isAtEnd = (visible?.upperBound ?? 0) >= 0.995
        if isAtEnd, hasScrolled { markRead() }
        if isScrolling { barsVisible = isAtEnd }
    }

    private func markRead() {
        guard let id = current?.chapterId, chapters.first(where: { $0.id == id })?.isRead != true else { return }
        Task { try? await comics.setRead(true, chapters: [id]) }
    }

    func backToTop() {
        guard case .ready(let navigator) = state, let top = ComicPublication.top else { return }
        isScrolling = false
        isAtEnd = false
        Task { await navigator.go(to: top) }
    }
}
