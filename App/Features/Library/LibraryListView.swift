import BookStorage
import Core
import LibraryServices
import Persistence
import SwiftUI

/// The library's list: small cover, title, author, where it comes from, publication year, reading progress, and
/// download state. Sorted by title or author, a letter bar heads each letter's books and an A–Z index runs down the
/// right edge (P3.8).
/// See docs/UI_SPEC.md#library.
struct LibraryListView: View {
    let books: [Book]
    let downloadProgress: [Book.ID: Double]
    let authorFormat: AuthorDisplayFormat
    let files: BookFileStore?
    /// The books split by first letter (`LibraryLetterIndex`), or nil for no letter bars or index.
    var sections: [LibraryLetterSection]?
    @Environment(\.appPalette) private var palette

    var body: some View {
        ScrollViewReader { proxy in
            List {
                if let sections {
                    ForEach(sections) { section in
                        // A row, not a section header: its colours are the app's, and `scrollTo` finds it by id.
                        LibraryLetterSeparator(letter: section.letter)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(LibraryLetterSeparator.background(palette))
                            .listRowSeparator(.hidden)
                            .id(LetterRowID(section: section.id))
                        rows(books[section.range])
                    }
                } else {
                    rows(books[...])
                }
            }
            .listStyle(.plain)
            // So a letter bar is as tall as its text, not the 44-point minimum row; book rows are taller anyway.
            .environment(\.defaultMinListRowHeight, 0)
            .safeAreaInset(edge: .trailing, spacing: 0) {
                if let sections, sections.count > 1 {
                    LibraryLetterIndexBar(sections: sections) { proxy.scrollTo(LetterRowID(section: $0), anchor: .top) }
                }
            }
        }
    }

    private func rows(_ books: ArraySlice<Book>) -> some View {
        ForEach(books) { book in
            ThemedRows(plain: true) {
                LibraryListRow(
                    book: book,
                    status: book.fileStatus(downloadProgress: downloadProgress[book.id]),
                    authorFormat: authorFormat,
                    files: files
                )
            }
        }
    }
}

/// A letter bar's id in the list, apart from the books' ids.
private struct LetterRowID: Hashable {
    let section: LibraryLetterSection.ID
}

private struct LibraryListRow: View {
    let book: Book
    let status: BookFileStatus
    let authorFormat: AuthorDisplayFormat
    let files: BookFileStore?
    @ScaledMetric(relativeTo: .body) private var coverWidth = 44
    @Environment(\.openBook) private var openBook

    /// "1971 · 42%", leaving out what the book doesn't have.
    private var details: String? {
        let parts = [book.publicationYear.map { String($0) }, book.readingPercent.map { "\($0)%" }].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        let accessibility = BookAccessibility(book: book, status: status, authorFormat: authorFormat)
        Button {
            openBook(book)
        } label: {
            content
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibility.label)
        .accessibilityValue(accessibility.value)
        .accessibilityHint(accessibility.hint)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("library-book")
        .bookContextMenu(book: book, status: status, authorFormat: authorFormat, files: files)
    }

    private var content: some View {
        HStack(spacing: 12) {
            BookCover(book: book, authorFormat: authorFormat, files: files)
                .frame(width: coverWidth)
            VStack(alignment: .leading, spacing: 2) {
                Text(book.title).font(.headline).lineLimit(2)
                Text(AuthorNameFormatter.string(for: book.authorName, in: authorFormat))
                    .font(.subheadline)
                    .foregroundStyle(.secondaryText)
                HStack(spacing: 4) {
                    BookSourceGlyph(book: book)
                    if let details {
                        Text(details).monospacedDigit()
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondaryText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            BookFileStatusGlyph(status: status)
        }
        .contentShape(Rectangle())
    }
}
