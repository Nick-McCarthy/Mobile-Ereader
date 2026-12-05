import Core
import LibraryServices
import SwiftUI

/// The bar above the books under one letter, when the library is sorted by title or author (P3.8). A heading for
/// VoiceOver, so the rotor's *Headings* moves letter by letter. See docs/UI_SPEC.md#library.
struct LibraryLetterSeparator: View {
    let letter: String
    @Environment(\.appPalette) private var palette

    var body: some View {
        Text(letter)
            .font(.headline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
            .padding(.vertical, 4)
            .background(Self.background(palette))
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("library-letter-\(letter)")
    }

    /// The bar's colour: the appearance's row colour, or the system's grouped-row grey.
    static func background(_ palette: AppPalette?) -> Color {
        palette.map { Color(rgb: $0.rowBackground) } ?? Color(uiColor: .secondarySystemBackground)
    }
}

/// The A–Z index down the right edge of the library, when it's sorted by title or author (P3.8). Tapping a letter,
/// or sliding a finger along the index, scrolls to that letter's books (or the next letter that has some). When the
/// screen is too short for every letter (in landscape, or at larger text sizes, since the letters grow with Dynamic
/// Type), dots stand for the ones left out, and sliding still reaches each letter.
/// VoiceOver reads it as one adjustable element: swipe up or down to move a letter at a time. The letters are drawn in
/// a `Canvas`, so they aren't accessibility elements of their own (as texts, the audit checked each letter apart from
/// the control, and reported them as dots replaced letters at larger sizes). It has the screen's own background,
/// since the list's rows (and their covers) scroll under it and the letters must keep their contrast.
struct LibraryLetterIndexBar: View {
    let sections: [LibraryLetterSection]
    let onSelect: (LibraryLetterSection.ID) -> Void
    @Environment(\.appPalette) private var palette
    @Environment(\.self) private var environment
    /// The letter under the finger, so a slide scrolls only when it reaches another letter.
    @State private var touched: String?
    /// The letter VoiceOver last moved to.
    @State private var adjusted: String?
    /// Scaled with the letters' text style: at larger sizes fewer letters fit, and `shownLetters` puts dots between.
    @ScaledMetric(relativeTo: .caption2) private var rowHeight: CGFloat = 15
    @ScaledMetric(relativeTo: .caption2) private var width: CGFloat = 20

    var body: some View {
        GeometryReader { proxy in
            let shown = LibraryLetterIndex.shownLetters(slots: Int(proxy.size.height / rowHeight))
            let accent = AccessibleAccentStyle().resolve(in: environment)
            Canvas { context, size in
                for (index, letter) in shown.enumerated() {
                    let text = context.resolve(
                        Text(letter).font(.caption2.weight(.semibold)).foregroundStyle(accent)
                    )
                    context.draw(text, at: CGPoint(x: size.width / 2, y: (CGFloat(index) + 0.5) * rowHeight))
                }
            }
            .frame(width: width, height: CGFloat(shown.count) * rowHeight)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        touch(at: drag.location.y / (CGFloat(shown.count) * rowHeight))
                    }
                    .onEnded { _ in touched = nil }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Jump to Letter")
            .accessibilityValue(adjusted ?? "")
            .accessibilityAdjustableAction(adjust)
            .accessibilityIdentifier("library-letter-index")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: width)
        .background(palette.map { Color(rgb: $0.background) } ?? Color(uiColor: .systemBackground))
        .sensoryFeedback(.selection, trigger: touched) { _, new in new != nil }
    }

    /// `fraction` is how far down the index the finger is, from 0 at the top to 1 at the bottom.
    private func touch(at fraction: CGFloat) {
        let letters = LibraryLetterIndex.letters
        let index = min(max(Int(fraction * CGFloat(letters.count)), 0), letters.count - 1)
        let letter = letters[index]
        guard letter != touched else { return }
        touched = letter
        if let target = LibraryLetterIndex.target(for: letter, in: sections) {
            onSelect(target)
        }
    }

    /// Moves to the next or previous letter that has books.
    private func adjust(_ direction: AccessibilityAdjustmentDirection) {
        var present: [String] = []
        for section in sections where !present.contains(section.letter) {
            present.append(section.letter)
        }
        guard !present.isEmpty else { return }
        let current = adjusted.flatMap { present.firstIndex(of: $0) }
        let next: Int
        if direction == .increment {
            next = current.map { min($0 + 1, present.count - 1) } ?? 0
        } else if direction == .decrement {
            next = current.map { max($0 - 1, 0) } ?? 0
        } else {
            return
        }
        adjusted = present[next]
        if let target = LibraryLetterIndex.target(for: present[next], in: sections) {
            onSelect(target)
        }
    }
}
