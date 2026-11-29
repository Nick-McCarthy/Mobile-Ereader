import BookStorage
import Core
import Foundation
import Persistence
import SwiftUI

/// A collapsible `List` section of books: a first row with the name, the book count, and a chevron that toggles
/// the section, and when expanded a horizontal row of covers. The toggle is a row rather than the section header,
/// because the list dims header text below the contrast the accessibility audit asks for. Shared by the library's
/// collections view (P3.4) and the Collections tab (P4.1), which adds a label under each cover (a series number),
/// a message for an empty section, a *See All* row, and swipe actions and a long-press menu on the header row.
/// See docs/UI_SPEC.md#collections-tab.
struct CollapsibleBookSection<Actions: View>: View {
    let title: String
    let books: [Book]
    @Binding var isExpanded: Bool
    let downloadProgress: [Book.ID: Double]
    let authorFormat: AuthorDisplayFormat
    let files: BookFileStore?
    /// Shown under a book's cover and read after its title, such as "#2" in a series.
    var labels: [Book.ID: String] = [:]
    /// Shown instead of the covers when the section has no books.
    var emptyMessage: LocalizedStringKey = "No books."
    /// Where *See All* goes, or nil for no *See All* row.
    var seeAll: ShelfRoute?
    /// Swipe actions and a long-press menu on the header row (VoiceOver offers them as actions).
    @ViewBuilder var headerActions: Actions

    var body: some View {
        Section {
            header
            if isExpanded {
                if books.isEmpty {
                    Text(emptyMessage)
                        .font(.subheadline)
                        .foregroundStyle(.secondaryText)
                        .accessibilityIdentifier("shelf-empty")
                } else {
                    CoverRow(
                        books: books,
                        labels: labels,
                        downloadProgress: downloadProgress,
                        authorFormat: authorFormat,
                        files: files
                    )
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                    if let seeAll {
                        NavigationLink(value: seeAll) {
                            Text("See All")
                                .foregroundStyle(.accessibleAccent)
                        }
                        .accessibilityLabel(String(localized: "See All in \(title)"))
                        .accessibilityIdentifier("see-all")
                    }
                }
            }
        }
    }
}

extension CollapsibleBookSection {
    @ViewBuilder
    fileprivate var header: some View {
        let button = SectionHeaderButton(title: title, count: books.count, isExpanded: $isExpanded)
        if Actions.self == EmptyView.self {
            button
        } else {
            button
                .swipeActions(edge: .trailing, allowsFullSwipe: false) { headerActions }
                .contextMenu { headerActions }
        }
    }
}

extension CollapsibleBookSection where Actions == EmptyView {
    /// A section without header actions or *See All*, for the library's collections view.
    init(
        title: String,
        books: [Book],
        isExpanded: Binding<Bool>,
        downloadProgress: [Book.ID: Double],
        authorFormat: AuthorDisplayFormat,
        files: BookFileStore?
    ) {
        self.init(
            title: title,
            books: books,
            isExpanded: isExpanded,
            downloadProgress: downloadProgress,
            authorFormat: authorFormat,
            files: files,
            headerActions: { EmptyView() }
        )
    }
}

/// "1 book", "2 books": the count beside a collection's or series' name.
enum BookCount {
    static func text(_ count: Int) -> String {
        String(AttributedString(localized: "^[\(count) book](inflect: true)").characters)
    }
}

/// A screen the Collections tab pushes: the full grid of a collection's or a series' books.
enum ShelfRoute: Hashable {
    case collection(BookCollection.ID)
    case series(Series.ID)
}

private struct SectionHeaderButton: View {
    let title: String
    let count: Int
    @Binding var isExpanded: Bool

    private var countText: String { BookCount.text(count) }

    var body: some View {
        Button {
            withAnimation { isExpanded.toggle() }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(countText)
                    .font(.subheadline)
                    .foregroundStyle(.secondaryText)
                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondaryText)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(countText)")
        .accessibilityValue(isExpanded ? String(localized: "Expanded") : String(localized: "Collapsed"))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("collection-header")
    }
}

/// Covers in a horizontal row, each with its download badge and optional label; tapping one opens or downloads
/// it, and a long press shows the book's menu. VoiceOver reads each cover as its book.
private struct CoverRow: View {
    let books: [Book]
    let labels: [Book.ID: String]
    let downloadProgress: [Book.ID: Double]
    let authorFormat: AuthorDisplayFormat
    let files: BookFileStore?
    @ScaledMetric(relativeTo: .body) private var coverWidth = 84
    @Environment(\.openBook) private var openBook

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(books) { book in
                    let status = book.fileStatus(downloadProgress: downloadProgress[book.id])
                    let accessibility = BookAccessibility(book: book, status: status, authorFormat: authorFormat)
                    let label = labels[book.id]
                    Button {
                        openBook(book)
                    } label: {
                        VStack(spacing: 4) {
                            BookCover(book: book, authorFormat: authorFormat, files: files)
                                .overlay(alignment: .topTrailing) { BookFileStatusBadge(status: status) }
                            if let label {
                                Text(label)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondaryText)
                            }
                        }
                        .frame(width: coverWidth)
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(label.map { "\(accessibility.label), \($0)" } ?? accessibility.label)
                    .accessibilityValue(accessibility.value)
                    .accessibilityHint(accessibility.hint)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("library-book")
                    .bookContextMenu(book: book, status: status, authorFormat: authorFormat, files: files)
                }
            }
            .padding(.horizontal)
        }
        .scrollIndicators(.hidden)
    }
}
