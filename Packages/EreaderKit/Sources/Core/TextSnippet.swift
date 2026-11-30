import Foundation

/// Tidies text taken from a book (untrusted) for display on one or two lines: a bookmark's snippet, a chapter
/// title. Line breaks, tabs, and other control characters become single spaces, the ends are trimmed, and long text
/// is cut with an ellipsis.
public enum TextSnippet {
    private static let separators = CharacterSet.whitespacesAndNewlines
        .union(CharacterSet(charactersIn: Unicode.Scalar(0x00)...Unicode.Scalar(0x1F)))
        .union(CharacterSet(charactersIn: Unicode.Scalar(0x7F)...Unicode.Scalar(0x9F)))

    /// The tidied text, at most `maxLength` characters (ellipsis included), or nil if nothing is left.
    public static func make(_ text: String?, maxLength: Int) -> String? {
        guard let text, maxLength > 0 else { return nil }
        let words = text.components(separatedBy: separators).filter { !$0.isEmpty }
        guard !words.isEmpty else { return nil }
        let joined = words.joined(separator: " ")
        guard joined.count > maxLength else { return joined }
        let cut = joined.prefix(maxLength - 1).trimmingCharacters(in: .whitespaces)
        return cut + "…"
    }
}
