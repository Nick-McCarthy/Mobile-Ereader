import BookStorage
import Core
import Persistence
import SwiftUI

/// Which accordion the Collections tab shows.
enum CollectionsTabMode: String, CaseIterable, Identifiable {
    case collections
    case series

    static let storageKey = "collectionsTabMode"

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .collections: "Collections"
        case .series: "Series"
        }
    }
}

/// Collections tab (P4.1): a *Collections | Series* switch over an accordion of collapsible sections, each a
/// horizontal row of covers with *See All* (a full grid). Swiping a section's header renames or deletes it;
/// *Reorder* sets the collections' order; `+` creates one. Series list by name, their books in series order,
/// labelled "#1, #2…". Tapping and long-pressing a book work as in the library. See docs/UI_SPEC.md#collections-tab.
struct CollectionsView: View {
    @Environment(\.appEnvironment) private var environment
    @AppStorage(AuthorDisplayFormat.storageKey) private var authorFormat = AuthorDisplayFormat.asStored
    @AppStorage(CollectionsTabMode.storageKey) private var mode = CollectionsTabMode.collections
    @AppStorage(StoredIDSet.collectionsCollapsedKey) private var collapsedCollections = StoredIDSet()
    @AppStorage(StoredIDSet.seriesCollapsedKey) private var collapsedSeries = StoredIDSet()
    @State private var collections: [CollectionShelf] = []
    @State private var series: [SeriesShelf] = []
    /// Running downloads (0…1), from `DownloadManager`.
    @State private var downloadProgress: [Book.ID: Double] = [:]
    @State private var prompt: ShelfNamePrompt?
    @State private var deletion: ShelfDeletion?
    @State private var reordering = false

    var body: some View {
        NavigationStack {
            content
                .themedScreen()
                .safeAreaInset(edge: .top, spacing: 0) { modePicker }
                .navigationTitle("Collections")
                .navigationDestination(for: ShelfRoute.self) { route in shelfGrid(route) }
                .toolbar { toolbar }
                .sheet(isPresented: $reordering) {
                    ReorderCollectionsSheet(collections: collections.map(\.collection))
                }
                .modifier(ShelfEditing(prompt: $prompt, deletion: $deletion))
        }
        // Outside the stack, so pushed grids get the tap and long-press handling too.
        .modifier(BookOpeningHost())
        .task { await observeCollections() }
        .task { await observeSeries() }
        .task {
            guard let environment else { return }
            for await latest in environment.downloads.observeProgress() {
                downloadProgress = latest
            }
        }
    }

    private var files: BookFileStore? { environment?.files }

    private var modePicker: some View {
        Picker("Show", selection: $mode) {
            ForEach(CollectionsTabMode.allCases) { mode in
                Text(mode.title).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal)
        .padding(.vertical, 8)
        // Only behind the picker: by default a material extends into the safe area, where it covered (and blurred)
        // the large "Collections" title above it.
        .background(.bar, ignoresSafeAreaEdges: [])
        .accessibilityIdentifier("collections-mode")
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            if mode == .collections, collections.count > 1 {
                Button("Reorder", systemImage: "arrow.up.arrow.down") { reordering = true }
            }
        }
        ToolbarItem(placement: .primaryAction) {
            switch mode {
            case .collections: Button("New Collection", systemImage: "plus") { prompt = .newCollection }
            case .series: Button("New Series", systemImage: "plus") { prompt = .newSeries }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch mode {
        case .collections:
            if collections.isEmpty {
                EmptyStateView(
                    "No Collections",
                    systemImage: "rectangle.stack",
                    description: "Group books your way: create a collection, then add books to it from the library."
                ) {
                    Button("New Collection") { prompt = .newCollection }
                }
            } else {
                collectionsList
            }
        case .series:
            if series.isEmpty {
                EmptyStateView(
                    "No Series",
                    systemImage: "books.vertical",
                    description: "Books that name their series appear here in order. You can also create a series."
                ) {
                    Button("New Series") { prompt = .newSeries }
                }
            } else {
                seriesList
            }
        }
    }

    private var collectionsList: some View {
        List {
            ThemedRows {
                ForEach(collections) { shelf in
                    CollapsibleBookSection(
                        title: shelf.collection.name,
                        books: shelf.books,
                        isExpanded: expansion(shelf.id, in: $collapsedCollections),
                        downloadProgress: downloadProgress,
                        authorFormat: authorFormat,
                        files: files,
                        emptyMessage: "No books yet. Long-press a book in the library and choose Add to Collection.",
                        seeAll: .collection(shelf.id)
                    ) {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            deletion = .collection(shelf.collection)
                        }
                        Button("Rename", systemImage: "pencil") { prompt = .renameCollection(shelf.collection) }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private var seriesList: some View {
        List {
            ThemedRows {
                ForEach(series) { shelf in
                    CollapsibleBookSection(
                        title: shelf.series.name,
                        books: shelf.entries.map(\.book),
                        isExpanded: expansion(shelf.id, in: $collapsedSeries),
                        downloadProgress: downloadProgress,
                        authorFormat: authorFormat,
                        files: files,
                        labels: shelf.labels,
                        emptyMessage: "No books yet. Long-press a book in the library and choose Add to Series.",
                        seeAll: .series(shelf.id)
                    ) {
                        Button("Delete", systemImage: "trash", role: .destructive) { deletion = .series(shelf.series) }
                        Button("Rename", systemImage: "pencil") { prompt = .renameSeries(shelf.series) }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    /// The full grid of a collection's or a series' books, kept up to date from this tab's observations.
    @ViewBuilder
    private func shelfGrid(_ route: ShelfRoute) -> some View {
        switch route {
        case .collection(let id):
            let shelf = collections.first { $0.id == id }
            ShelfGridView(
                title: shelf?.collection.name ?? "",
                books: shelf?.books ?? [],
                labels: [:],
                downloadProgress: downloadProgress,
                authorFormat: authorFormat,
                files: files
            )
        case .series(let id):
            let shelf = series.first { $0.id == id }
            ShelfGridView(
                title: shelf?.series.name ?? "",
                books: shelf?.entries.map(\.book) ?? [],
                labels: shelf?.labels ?? [:],
                downloadProgress: downloadProgress,
                authorFormat: authorFormat,
                files: files
            )
        }
    }

    /// Expanded unless its id is in the stored collapsed set.
    private func expansion(_ id: String, in collapsed: Binding<StoredIDSet>) -> Binding<Bool> {
        Binding(
            get: { !collapsed.wrappedValue.ids.contains(id) },
            set: { expanded in
                if expanded {
                    collapsed.wrappedValue.ids.remove(id)
                } else {
                    collapsed.wrappedValue.ids.insert(id)
                }
            }
        )
    }

    private func observeCollections() async {
        guard let environment else { return }
        do {
            for try await latest in environment.repositories.collections.observeShelves() {
                collections = latest
            }
        } catch {
            collections = []
        }
    }

    private func observeSeries() async {
        guard let environment else { return }
        do {
            for try await latest in environment.repositories.series.observeShelves() {
                series = latest
            }
        } catch {
            series = []
        }
    }
}

extension SeriesShelf {
    /// "#1", "#2.5"… under each numbered book.
    var labels: [Book.ID: String] {
        var labels: [Book.ID: String] = [:]
        for entry in entries {
            if let position = entry.position {
                labels[entry.book.id] = String(localized: "#\(position.formatted())")
            }
        }
        return labels
    }
}

/// A pushed screen: every book of one collection or series in the library's grid.
private struct ShelfGridView: View {
    let title: String
    let books: [Book]
    let labels: [Book.ID: String]
    let downloadProgress: [Book.ID: Double]
    let authorFormat: AuthorDisplayFormat
    let files: BookFileStore?

    var body: some View {
        Group {
            if books.isEmpty {
                EmptyStateView(
                    "No Books",
                    systemImage: "books.vertical",
                    description: "Long-press a book in the library to add it here."
                )
            } else {
                LibraryGridView(
                    books: books,
                    labels: labels,
                    downloadProgress: downloadProgress,
                    authorFormat: authorFormat,
                    files: files
                )
            }
        }
        .themedScreen()
        .navigationTitle(title)
    }
}
