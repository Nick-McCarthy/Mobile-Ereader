import Core
import LibraryServices
import Persistence
import Testing

@Suite("Library letter separators and index")
struct LibraryLetterIndexTests {
    private func book(_ title: String?, author: String? = "Someone") -> Book {
        Book(id: title ?? "placeholder", sourceKind: .local, title: title, authorRaw: author)
    }

    @Test("Splits titles where the first letter changes, ignoring articles, with digits and placeholders under #")
    func titleSections() throws {
        let books = [
            book("1984"), book("Anathem"), book("An Apple"), book("The Left Hand of Darkness"),
            book("Lud-in-the-Mist"), book("Émile"), book(nil),
        ]
        let sections = try #require(LibraryLetterIndex.sections(for: books, sort: .title))
        #expect(sections.map(\.letter) == ["#", "A", "L", "E", "#"])
        #expect(sections.map(\.range) == [0..<1, 1..<3, 3..<5, 5..<6, 6..<7])
        #expect(sections.map(\.id) == [0, 1, 2, 3, 4])
    }

    @Test("Author sections use the family name")
    func authorSections() throws {
        let books = [
            book("A", author: "Iain Banks"), book("B", author: "Banks, Iain"),
            book("C", author: "Neal Stephenson"), book("D", author: nil),
        ]
        let sections = try #require(LibraryLetterIndex.sections(for: books, sort: .author))
        #expect(sections.map(\.letter) == ["B", "S", "#"])
        #expect(sections.map(\.range) == [0..<2, 2..<3, 3..<4])
    }

    @Test(
        "Sorts that aren't alphabetical have no sections",
        arguments: [LibrarySortOrder.recentlyViewed, .publicationDate, .downloadState]
    )
    func noSections(sort: LibrarySortOrder) {
        #expect(LibraryLetterIndex.sections(for: [book("Anathem")], sort: sort) == nil)
    }

    @Test("An empty library has no sections")
    func empty() {
        #expect(LibraryLetterIndex.sections(for: [], sort: .title) == [])
    }

    @Test(
        "Letters ignore case, accents, and leading spaces; anything else is #",
        arguments: [
            ("anathem", "A"), ("  Zed", "Z"), ("Émile", "E"), ("Война", "#"), ("42", "#"), ("", "#"),
            ("\"Quoted\"", "#"), ("ß", "#"),
        ]
    )
    func letterOf(text: String, expected: String) {
        #expect(LibraryLetterIndex.letter(of: text) == expected)
    }

    @Test("Choosing a letter goes to its first section, else the next letter with books, else the one before")
    func target() {
        let sections = [
            LibraryLetterSection(id: 0, letter: "#", range: 0..<1),
            LibraryLetterSection(id: 1, letter: "C", range: 1..<2),
            LibraryLetterSection(id: 2, letter: "M", range: 2..<3),
            LibraryLetterSection(id: 3, letter: "#", range: 3..<4),
        ]
        #expect(LibraryLetterIndex.target(for: "C", in: sections) == 1)
        #expect(LibraryLetterIndex.target(for: "A", in: sections) == 1)
        #expect(LibraryLetterIndex.target(for: "D", in: sections) == 2)
        #expect(LibraryLetterIndex.target(for: "#", in: sections) == 0)
        let noHash = Array(sections[1...2])
        #expect(LibraryLetterIndex.target(for: "Z", in: noHash) == 2)
        #expect(LibraryLetterIndex.target(for: "?", in: sections) == nil)
        #expect(LibraryLetterIndex.target(for: "A", in: []) == nil)
    }

    @Test("When the index doesn't fit, it shows letters from A to # with dots between")
    func shownLetters() {
        #expect(LibraryLetterIndex.shownLetters(slots: 40) == LibraryLetterIndex.letters)
        #expect(LibraryLetterIndex.shownLetters(slots: 27).count == 27)
        let five = LibraryLetterIndex.shownLetters(slots: 6)
        #expect(five == ["A", "•", "N", "•", "#"])
        #expect(LibraryLetterIndex.shownLetters(slots: 1) == ["A", "•", "#"])
        let odd = LibraryLetterIndex.shownLetters(slots: 15)
        #expect(odd.count == 15)
        #expect(odd.first == "A")
        #expect(odd.last == "#")
    }
}
