import BookStorage
import Core
import LibraryServices
import Persistence
import SwiftUI
import UniformTypeIdentifiers

/// Comics tab (P7): the grid or list of comics from the linked comics folders, sorted and searched like the library,
/// with pull to refresh. Tapping a comic pushes its chapters. See docs/COMICS.md#screens.
struct ComicsView: View {
    @Environment(\.appEnvironment) private var environment
    @Environment(SyncCoordinator.self) private var sync
    @AppStorage(LibraryViewMode.comicsStorageKey) private var viewMode = LibraryViewMode.grid
    @AppStorage(ComicSortMenu.sortKey) private var sort = ComicSortOrder.recentlyViewed
    @AppStorage(ComicSortMenu.reversedKey) private var sortReversed = false
    @State private var comics: [ComicSummary] = []
    @State private var searchText = ""

    var body: some View {
        NavigationStack {
            content
                .safeAreaInset(edge: .top, spacing: 0) { SyncBanner() }
                // Only with something to search, as in the library.
                .modifier(LibrarySearch(text: $searchText, isEnabled: !comics.isEmpty || !searchText.isEmpty))
                .themedScreen()
                .navigationTitle("Comics")
                .toolbar {
                    ToolbarItemGroup(placement: .topBarLeading) {
                        LibraryViewModeMenu(mode: $viewMode, modes: [.grid, .list])
                        ComicSortMenu(sort: $sort, reversed: $sortReversed)
                    }
                }
                .navigationDestination(for: ComicRoute.self) { route in
                    ComicChaptersView(comicId: route.id)
                }
        }
        .task {
            guard let environment else { return }
            do {
                for try await latest in environment.repositories.comics.observeComics() {
                    comics = latest
                }
            } catch {
                comics = []
            }
        }
    }

    @ViewBuilder private var content: some View {
        let shown = comics.arranged(by: sort, reversed: sortReversed, searchText: searchText)
        if comics.isEmpty {
            ComicsEmptyView()
        } else if shown.isEmpty {
            ScrollableUnavailableView {
                ContentUnavailableView(
                    "No Results",
                    systemImage: "magnifyingglass",
                    description: Text("No comics match “\(searchText)”. Check the spelling or try other words.")
                        .foregroundStyle(.secondaryText)
                )
            }
        } else if viewMode == .list {
            List {
                ForEach(shown) { summary in
                    ThemedRows(plain: true) { ComicListRow(summary: summary, files: environment?.files) }
                }
            }
            .listStyle(.plain)
            .refreshable { await sync.sync() }
        } else {
            ScrollView {
                // The library grid's columns.
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 110), spacing: 16, alignment: .top)],
                    spacing: 20
                ) {
                    ForEach(shown) { ComicGridCell(summary: $0, files: environment?.files) }
                }
                .padding()
            }
            .refreshable { await sync.sync() }
        }
    }
}

/// Opens a comic's chapters.
struct ComicRoute: Hashable {
    var id: Comic.ID
}

/// "1 chapter", "12 chapters".
enum ChapterCount {
    static func text(_ count: Int) -> String {
        String(AttributedString(localized: "^[\(count) chapter](inflect: true)").characters)
    }
}

extension ComicSummary {
    /// "12 chapters", then how many are read once any is.
    var chaptersText: String {
        guard readCount > 0 else { return ChapterCount.text(chapterCount) }
        return String(localized: "\(ChapterCount.text(chapterCount)) · \(readCount) read")
    }
}

private struct ComicGridCell: View {
    let summary: ComicSummary
    let files: BookFileStore?

    var body: some View {
        NavigationLink(value: ComicRoute(id: summary.id)) {
            VStack(alignment: .leading, spacing: 4) {
                CoverView(title: summary.comic.title, subtitle: "", coverPath: summary.comic.coverPath, files: files)
                    .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
                Group {
                    Text(summary.comic.title)
                        .font(.subheadline.weight(.medium))
                    Text(summary.chaptersText)
                        .font(.caption)
                        .foregroundStyle(.secondaryText)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(ComicAccessibility(summary: summary))
    }
}

private struct ComicListRow: View {
    let summary: ComicSummary
    let files: BookFileStore?
    @ScaledMetric(relativeTo: .body) private var coverWidth = 44

    var body: some View {
        NavigationLink(value: ComicRoute(id: summary.id)) {
            HStack(spacing: 12) {
                CoverView(title: summary.comic.title, subtitle: "", coverPath: summary.comic.coverPath, files: files)
                    .frame(width: coverWidth)
                VStack(alignment: .leading, spacing: 2) {
                    Text(summary.comic.title).font(.headline)
                    Text(summary.chaptersText)
                        .font(.subheadline)
                        .foregroundStyle(.secondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .modifier(ComicAccessibility(summary: summary))
    }
}

/// One VoiceOver element per comic: its title, with the chapters as its value.
private struct ComicAccessibility: ViewModifier {
    let summary: ComicSummary

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(summary.comic.title)
            .accessibilityValue(summary.chaptersText)
            .accessibilityHint("Shows the chapters.")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("comic")
    }
}

/// The Comics tab with no comics: how the folder has to be laid out, and *Connect iCloud Drive*. Dropbox and OneDrive
/// are linked in Settings › Comic Sources.
private struct ComicsEmptyView: View {
    @Environment(\.appEnvironment) private var environment
    @Environment(SyncCoordinator.self) private var sync
    @State private var pickingFolder = false
    @State private var errorMessage: String?

    var body: some View {
        EmptyStateView(
            "No Comics Yet",
            systemImage: "book.pages",
            description: ComicFolderExample.instructions
        ) {
            ComicFolderExample()
            Button("Connect iCloud Drive") { pickingFolder = true }
                .accessibilityHint("Choose a folder of comics to link")
            Text("To use Dropbox or OneDrive, open Settings, then Comic Sources.")
                .font(.footnote)
                .foregroundStyle(.secondaryText)
        }
        .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { result in
            guard case .success(let url) = result else { return }
            Task {
                errorMessage = await FolderLinking.link(
                    url, content: .comics, environment: environment, sync: sync)
            }
        }
        .alert(
            "Couldn't Link Folder",
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }
}

/// A picture of the folder layout the app reads (`ComicPath`). VoiceOver reads it as a sentence.
struct ComicFolderExample: View {
    static let instructions: LocalizedStringKey = """
        Make a folder for each comic, with a CBZ file for each chapter. Then link the folder they're all in.
        """

    private struct Line: Identifiable {
        let id: Int
        let depth: Int
        let icon: String
        let name: LocalizedStringKey
    }

    private let lines = [
        Line(id: 0, depth: 0, icon: "folder.fill", name: "Comics (link this folder)"),
        Line(id: 1, depth: 1, icon: "folder", name: "My First Comic"),
        Line(id: 2, depth: 2, icon: "doc", name: "Chapter 1.cbz"),
        Line(id: 3, depth: 2, icon: "doc", name: "Chapter 2.cbz"),
        Line(id: 4, depth: 1, icon: "folder", name: "My Second Comic"),
        Line(id: 5, depth: 2, icon: "doc", name: "Chapter 1.cbz"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(lines) { line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: line.icon).foregroundStyle(.accessibleAccent)
                    Text(line.name)
                }
                .padding(.leading, CGFloat(line.depth) * 20)
            }
        }
        .font(.subheadline)
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            """
            Example: link a folder named Comics. Inside it is a folder for each comic. \
            Inside each of those is a CBZ file for each chapter.
            """
        )
    }
}

/// The Comics tab's *Sort* menu, like the library's.
struct ComicSortMenu: View {
    @Binding var sort: ComicSortOrder
    @Binding var reversed: Bool

    nonisolated static let sortKey = "comicSort"
    nonisolated static let reversedKey = "comicSortReversed"

    var body: some View {
        Menu {
            Picker("Sort By", selection: $sort) {
                ForEach(ComicSortOrder.allCases, id: \.self) { order in
                    Text(order.title).tag(order)
                }
            }
            Picker("Order", selection: $reversed) {
                Text(sort.directionTitle(reversed: false)).tag(false)
                Text(sort.directionTitle(reversed: true)).tag(true)
            }
        } label: {
            Label("Sort", systemImage: "arrow.up.arrow.down")
        }
    }
}

extension ComicSortOrder {
    fileprivate var title: LocalizedStringKey {
        switch self {
        case .recentlyViewed: "Recently Viewed"
        case .title: "Title"
        case .dateAdded: "Date Added"
        }
    }

    fileprivate func directionTitle(reversed: Bool) -> LocalizedStringKey {
        switch (self, reversed) {
        case (.recentlyViewed, false): "Most Recent First"
        case (.recentlyViewed, true): "Least Recent First"
        case (.title, false): "A to Z"
        case (.title, true): "Z to A"
        case (.dateAdded, false): "Newest First"
        case (.dateAdded, true): "Oldest First"
        }
    }
}
