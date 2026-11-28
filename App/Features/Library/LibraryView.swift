import BookStorage
import Core
import LibraryServices
import Persistence
import SwiftUI
import UniformTypeIdentifiers

/// Library tab: the grid or list of books (P3.1), sorted (P3.2) and searched (P3.3), Files import (P1.5), and
/// pull to refresh (P2.8), with a collections view (P3.4). Tapping a book opens it, downloading it first (P3.5);
/// long-pressing one shows its menu (P3.6). See docs/UI_SPEC.md#library.
struct LibraryView: View {
    @Environment(\.appEnvironment) private var environment
    @Environment(BookImportController.self) private var importController
    @Environment(SyncCoordinator.self) private var sync
    @AppStorage("authorDisplayFormat") private var authorFormat = AuthorDisplayFormat.asStored
    @AppStorage(LibraryViewMode.storageKey) private var viewMode = LibraryViewMode.grid
    @AppStorage(LibrarySortMenu.sortKey) private var sort = LibrarySortOrder.recentlyViewed
    @AppStorage(LibrarySortMenu.reversedKey) private var sortReversed = false
    @State private var books: [Book] = []
    /// Running downloads (0…1), from `DownloadManager`.
    @State private var downloadProgress: [Book.ID: Double] = [:]
    @State private var showingImporter = false
    /// What's typed in the search field, and the same text once typing pauses, which is what the query uses.
    @State private var searchText = ""
    @State private var searchQuery = ""
    /// Whether the whole library is empty, from the last unfiltered results; kept while a search is active.
    @State private var libraryIsEmpty = true
    /// The book open in the reader (a placeholder until Phase 5), and the last tap that couldn't open one.
    @State private var reading: Book?
    @State private var openFailure: OpenFailure?
    /// The long-press menu's sheet, a removal waiting to be confirmed, and the last change that failed.
    @State private var bookSheet: BookSheet?
    @State private var removal: PendingRemoval?
    @State private var menuFailure: String?

    var body: some View {
        NavigationStack {
            Group {
                if books.isEmpty, !searchQuery.isEmpty {
                    // Not `ContentUnavailableView.search`: its description uses the system secondary colour,
                    // which the accessibility audit flags for contrast.
                    ScrollableUnavailableView {
                        ContentUnavailableView(
                            "No Results",
                            systemImage: "magnifyingglass",
                            description: Text("No books match “\(searchQuery)”. Check the spelling or try other words.")
                                .foregroundStyle(.secondaryText)
                        )
                    }
                } else if books.isEmpty {
                    ContentUnavailableView(
                        "No Books Yet",
                        systemImage: "books.vertical",
                        description: Text("Import an EPUB or connect iCloud Drive, Dropbox, or OneDrive in Settings.")
                            .foregroundStyle(.secondaryText)
                    )
                } else {
                    switch viewMode {
                    case .grid:
                        LibraryGridView(
                            books: books,
                            downloadProgress: downloadProgress,
                            authorFormat: authorFormat,
                            files: environment?.files
                        )
                        .refreshable { await sync.sync() }
                    case .list:
                        LibraryListView(
                            books: books,
                            downloadProgress: downloadProgress,
                            authorFormat: authorFormat,
                            files: environment?.files
                        )
                        .refreshable { await sync.sync() }
                    case .collections:
                        LibraryCollectionsView(
                            books: books,
                            downloadProgress: downloadProgress,
                            authorFormat: authorFormat,
                            files: environment?.files
                        )
                        .refreshable { await sync.sync() }
                    }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) { SyncBanner() }
            // Only with something to search: an empty library has nothing to find, and the bar leaves its empty
            // state too little room at large Dynamic Type sizes. The default "Search" prompt, because a longer one
            // is clipped at large sizes.
            .modifier(LibrarySearch(text: $searchText, isEnabled: !libraryIsEmpty || !searchText.isEmpty))
            .task(id: searchText) { await debounceSearch() }
            // On the content rather than the stack, so it doesn't share a view with the error alert.
            .alert(
                "Already in Your Library",
                isPresented: Binding(get: { !importController.duplicates.isEmpty }, set: { _ in }),
                presenting: importController.duplicates.first
            ) { _ in
                Button("Replace") { importController.resolveFirstDuplicate(.replace) }
                Button("Keep Both") { importController.resolveFirstDuplicate(.keepBoth) }
                Button("Skip", role: .cancel) { importController.resolveFirstDuplicate(.skip) }
            } message: { duplicate in
                Text("“\(duplicate.title)” is already in your library. Replace it, or keep both?")
            }
            .navigationTitle("Library")
            .environment(\.openBook, OpenBookAction { book in Task { await open(book) } })
            .fullScreenCover(item: $reading) { book in ReaderPlaceholderView(book: book) }
            .environment(\.bookMenu, BookMenuAction { book, command in handle(command, for: book) })
            .sheet(item: $bookSheet) { sheet in
                switch sheet {
                case .details(let book): BookDetailsSheet(book: book)
                case .collections(let book): BookCollectionsSheet(book: book)
                case .series(let book): BookSeriesSheet(book: book)
                }
            }
            .confirmationDialog(
                removal?.title ?? "",
                isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
                titleVisibility: .visible,
                presenting: removal
            ) { removal in
                Button(removal.buttonTitle, role: .destructive) { Task { await remove(removal) } }
                Button("Cancel", role: .cancel) {}
            } message: { removal in
                Text(removal.message)
            }
            .alert(
                "Couldn't Change the Book",
                isPresented: Binding(get: { menuFailure != nil }, set: { if !$0 { menuFailure = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(menuFailure ?? "")
            }
            .alert(
                openFailure?.alertTitle ?? "",
                isPresented: Binding(get: { openFailure != nil }, set: { if !$0 { openFailure = nil } }),
                presenting: openFailure
            ) { _ in
                Button("OK", role: .cancel) {}
            } message: { failure in
                Text(failure.message)
            }
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    LibraryViewModeMenu(mode: $viewMode)
                    LibrarySortMenu(sort: $sort, reversed: $sortReversed)
                }
                ToolbarItem(placement: .primaryAction) {
                    if importController.isImporting {
                        ProgressView().accessibilityLabel("Importing Books")
                    } else {
                        Button("Import Books", systemImage: "plus") { showingImporter = true }
                    }
                }
            }
            .fileImporter(
                isPresented: $showingImporter,
                allowedContentTypes: [.epub],
                allowsMultipleSelection: true,
                onCompletion: { result in importPicked(result) }
            )
            .alert(
                "Import Failed",
                isPresented: Binding(
                    get: { importController.errorMessage != nil },
                    set: { if !$0 { importController.errorMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(importController.errorMessage ?? "")
            }
        }
        // Restarts the observation whenever the sort changes.
        .task(id: query) {
            guard let environment else { return }
            let query = query
            do {
                for try await latest in environment.repositories.books.observeLibrary(query) {
                    books = latest
                    if query.searchText.isEmpty { libraryIsEmpty = latest.isEmpty }
                }
            } catch {
                books = []
            }
        }
        .task {
            guard let environment else { return }
            for await latest in environment.downloads.observeProgress() {
                downloadProgress = latest
            }
        }
    }
}

extension LibraryView {
    fileprivate var query: LibraryQuery {
        LibraryQuery(sort: sort, reversed: sortReversed, searchText: searchQuery)
    }

    /// Opens the tapped book, downloading it first if needed; a tap on a downloading book cancels it (P3.5).
    fileprivate func open(_ book: Book) async {
        guard let environment else { return }
        switch await environment.opener.tap(book.id) {
        case .open(let opened): reading = opened
        case .cancelled: break
        case .failed(let reason): openFailure = OpenFailure(title: book.title, reason: reason)
        }
    }

    /// A long-press menu item (P3.6). Sheets and confirmations show here; the rest happens at once.
    fileprivate func handle(_ command: BookMenuCommand, for book: Book) {
        guard let environment else { return }
        switch command {
        case .editDetails: bookSheet = .details(book)
        case .addToCollection: bookSheet = .collections(book)
        case .addToSeries: bookSheet = .series(book)
        case .download:
            Task {
                if let reason = await environment.opener.download(book.id) {
                    openFailure = OpenFailure(title: book.title, reason: reason)
                }
            }
        case .cancelDownload:
            Task { await environment.downloads.cancel(book.id) }
        case .removeDownload where book.isDetached:
            // Its only copy: the book goes too, so ask first.
            removal = PendingRemoval(book: book, kind: .downloadAndBook)
        case .removeDownload:
            Task {
                do {
                    try await environment.downloads.removeDownload(book.id)
                } catch {
                    menuFailure = String(localized: "The download of “\(book.title)” couldn't be removed. Try again.")
                }
            }
        case .removeFromLibrary:
            removal = PendingRemoval(book: book, kind: .fromLibrary)
        }
    }

    fileprivate func remove(_ removal: PendingRemoval) async {
        guard let environment else { return }
        do {
            switch removal.kind {
            case .downloadAndBook: try await environment.downloads.removeDownload(removal.book.id)
            case .fromLibrary: try await environment.editor.removeFromLibrary(removal.book.id)
            }
        } catch {
            menuFailure = String(localized: "“\(removal.book.title)” couldn't be removed. Try again.")
        }
    }

    /// Passes the typed text to the query once typing pauses for 150 ms; clearing the field applies at once.
    /// Each keystroke restarts this task, which cancels the previous wait.
    fileprivate func debounceSearch() async {
        let text = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            do {
                try await Task.sleep(for: .milliseconds(150))
            } catch {
                return
            }
        }
        searchQuery = text
    }

    /// The picker's URLs are security-scoped; the importer opens and closes access around its copy.
    fileprivate func importPicked(_ result: Result<[URL], any Error>) {
        guard case .success(let urls) = result else { return }
        Task { await importController.importBooks(urls) }
    }
}

/// `.searchable`, or nothing when there's nothing to search.
private struct LibrarySearch: ViewModifier {
    @Binding var text: String
    let isEnabled: Bool

    func body(content: Content) -> some View {
        if isEnabled {
            // The default placement: it may start collapsed, and pulling the library down shows it.
            content.searchable(text: $text)
        } else {
            content
        }
    }
}

/// Shows an empty state centred as it is, or in a scroll view when larger Dynamic Type makes it taller than the
/// space it has (the search bar leaves less room), so the text is never clipped. `ViewThatFits` rather than a
/// `GeometryReader`-sized scroll view, whose height feeds back through the collapsing search bar.
private struct ScrollableUnavailableView<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
    }
}
