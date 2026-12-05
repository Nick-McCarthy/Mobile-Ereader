import Core
import Foundation
import Persistence

/// A run of books, next to each other in the library, that start with the same letter: the part of the list or
/// grid under one letter separator (P3.8). See docs/UI_SPEC.md#library.
public struct LibraryLetterSection: Identifiable, Equatable, Sendable {
    /// Its place among the sections, so the id stays unique when a letter has two runs: "#" for titles starting
    /// with a digit comes first, and "#" for placeholder titles comes last.
    public let id: Int
    /// "A" to "Z", or "#" for anything else: digits, punctuation, other scripts, and placeholders.
    public let letter: String
    /// Where its books are in the library's array.
    public let range: Range<Int>

    public init(id: Int, letter: String, range: Range<Int>) {
        self.id = id
        self.letter = letter
        self.range = range
    }
}

/// The letter separators and the A–Z index of the library, when it's sorted by title or author (P3.8).
public enum LibraryLetterIndex {
    /// The index's letters, top to bottom: A to Z, then "#" for everything else, as in Contacts.
    public static let letters: [String] = "ABCDEFGHIJKLMNOPQRSTUVWXYZ#".map(String.init)

    /// The books, in the order shown, split where the first letter of the sort key changes. Nil for sorts that
    /// aren't alphabetical, which have no separators.
    public static func sections(for books: [Book], sort: LibrarySortOrder) -> [LibraryLetterSection]? {
        guard sort == .title || sort == .author else { return nil }
        var sections: [LibraryLetterSection] = []
        var start = 0
        var current: String?
        for (position, book) in books.enumerated() {
            let letter = letter(for: book, sort: sort)
            if letter != current {
                if let current {
                    sections.append(LibraryLetterSection(id: sections.count, letter: current, range: start..<position))
                }
                current = letter
                start = position
            }
        }
        if let current {
            sections.append(LibraryLetterSection(id: sections.count, letter: current, range: start..<books.count))
        }
        return sections
    }

    /// The letter a book is filed under: from its sort title (so "The Hobbit" is under H), or from the author's
    /// family name, as the library sorts them (docs/DATA_MODEL.md#display-rules).
    public static func letter(for book: Book, sort: LibrarySortOrder) -> String {
        if sort == .author {
            return book.authorIsPlaceholder ? "#" : letter(of: book.authorFamily ?? book.authorRaw)
        }
        return book.titleIsPlaceholder ? "#" : letter(of: book.titleSort)
    }

    /// "A" to "Z" for text starting with a letter, ignoring case and accents ("Émile" is under E); otherwise "#".
    public static func letter(of text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "#" }
        let folded = String(first).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let upper = folded.uppercased()
        return letters.contains(upper) ? upper : "#"
    }

    /// The section to show when a letter in the index is chosen: that letter's first section, else the first
    /// section of the next letter that has books, else of the nearest letter before it. Nil with no sections.
    public static func target(for letter: String, in sections: [LibraryLetterSection]) -> LibraryLetterSection.ID? {
        guard let position = letters.firstIndex(of: letter) else { return nil }
        let candidates = Array(letters[position...]) + letters[..<position].reversed()
        for candidate in candidates {
            if let section = sections.first(where: { $0.letter == candidate }) {
                return section.id
            }
        }
        return nil
    }

    /// The index's rows when only `slots` fit: every letter if they all fit, otherwise letters spread from A to "#"
    /// with a "•" between each, standing for the letters left out (as UIKit's table index does). At least three
    /// rows, always an odd number, so it starts with A and ends with "#".
    public static func shownLetters(slots: Int) -> [String] {
        if slots >= letters.count { return letters }
        var count = max(slots, 3)
        if count.isMultiple(of: 2) { count -= 1 }
        let last = Double(letters.count - 1)
        return (0..<count).map { slot in
            if !slot.isMultiple(of: 2) { return "•" }
            return letters[Int((Double(slot) * last / Double(count - 1)).rounded())]
        }
    }
}
