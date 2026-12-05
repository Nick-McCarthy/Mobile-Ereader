import BookStorage
import Core
import LibraryServices
import Persistence
import SwiftUI

/// The library's grid: covers in adaptive columns of about 110 pt, title and author
/// under each (wrapped, not truncated: the audit flags a line limit as clipping at large Dynamic Type sizes), and
/// a download badge on the cover. Sorted by title or author, a letter bar heads each letter's books and an A–Z index
/// runs down the right edge (P3.8). The Collections tab's *See All* uses it too, with series numbers as labels.
/// See docs/UI_SPEC.md#library.
struct LibraryGridView: View {
    let books: [Book]
    /// Shown above a book's title and read after it, such as "#2" in a series.
    var labels: [Book.ID: String] = [:]
    let downloadProgress: [Book.ID: Double]
    let authorFormat: AuthorDisplayFormat
    let files: BookFileStore?
    /// The books split by first letter (`LibraryLetterIndex`), or nil for no letter bars or index.
    var sections: [LibraryLetterSection]?
    /// Not scaled with Dynamic Type: when larger type changes the column count, cells move to other rows, and the
    /// accessibility audit reports their text as not supporting Dynamic Type. Captions wrap instead, and the list
    /// view suits the largest sizes better.
    private let columnWidth: CGFloat = 110

    var body: some View {
        if let sections {
            ScrollViewReader { proxy in
                ScrollView {
                    // A grid per letter, in a stack whose ids `scrollTo` can reach even when the section isn't built.
                    LazyVStack(spacing: 12, pinnedViews: [.sectionHeaders]) {
                        ForEach(sections) { section in
                            Section {
                                grid(books[section.range]).padding(.horizontal).padding(.bottom, 8)
                            } header: {
                                LibraryLetterSeparator(letter: section.letter)
                            }
                        }
                    }
                    .padding(.vertical)
                }
                .safeAreaInset(edge: .trailing, spacing: 0) {
                    if sections.count > 1 {
                        LibraryLetterIndexBar(sections: sections) { proxy.scrollTo($0, anchor: .top) }
                    }
                }
            }
        } else {
            ScrollView {
                grid(books[...]).padding()
            }
        }
    }

    private func grid(_ books: ArraySlice<Book>) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: columnWidth), spacing: 16, alignment: .top)], spacing: 20) {
            ForEach(books) { book in
                LibraryGridCell(
                    book: book,
                    label: labels[book.id],
                    status: book.fileStatus(downloadProgress: downloadProgress[book.id]),
                    authorFormat: authorFormat,
                    files: files
                )
            }
        }
    }
}

private struct LibraryGridCell: View {
    let book: Book
    let label: String?
    let status: BookFileStatus
    let authorFormat: AuthorDisplayFormat
    let files: BookFileStore?
    @Environment(\.openBook) private var openBook

    var body: some View {
        let accessibility = BookAccessibility(book: book, status: status, authorFormat: authorFormat)
        Button {
            openBook(book)
        } label: {
            content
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

    private var content: some View {
        VStack(alignment: .leading, spacing: 4) {
            BookCover(book: book, authorFormat: authorFormat, files: files)
                .overlay(alignment: .topTrailing) { BookFileStatusBadge(status: status) }
                .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
            // Full height, so a grid row never squeezes the text when the type grows.
            Group {
                if let label {
                    Text(label)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondaryText)
                }
                Text(book.title)
                    .font(.subheadline.weight(.medium))
                Text(AuthorNameFormatter.string(for: book.authorName, in: authorFormat))
                    .font(.caption)
                    .foregroundStyle(.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}
