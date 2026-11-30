import Core
import Testing

@Suite("TextSnippet")
struct TextSnippetTests {
    @Test(
        "Whitespace and control characters collapse to single spaces",
        arguments: [
            ("  Chapter\n\tOne  ", "Chapter One"),
            ("A\u{0}B\u{1B}C\u{85}D", "A B C D"),
            ("Family 👨‍👩‍👧 kept", "Family 👨‍👩‍👧 kept"),
        ]
    )
    func tidies(text: String, expected: String) {
        #expect(TextSnippet.make(text, maxLength: 100) == expected)
    }

    @Test("Nothing left is nil")
    func empty() {
        #expect(TextSnippet.make(nil, maxLength: 10) == nil)
        #expect(TextSnippet.make(" \n\u{7} ", maxLength: 10) == nil)
        #expect(TextSnippet.make("text", maxLength: 0) == nil)
    }

    @Test("Long text is cut to the limit, ellipsis included")
    func cut() {
        #expect(TextSnippet.make("one two three", maxLength: 13) == "one two three")
        #expect(TextSnippet.make("one two three", maxLength: 9) == "one two…")
        #expect(TextSnippet.make(String(repeating: "a", count: 500), maxLength: 160)?.count == 160)
    }
}
