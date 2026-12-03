import Core
import Persistence
import ReadiumShared
import SwiftUI

// The reader's bookmarks drawer (P5.5), contents drawer (P5.6), and progress slider (P5.7). See docs/READER.md.

/// One entry in a book's table of contents, flattened in reading order with its depth, so deep tables can be
/// shown indented and collapsed. Titles come from the book (untrusted), so they're tidied and shown verbatim.
struct ContentsEntry: Identifiable, Equatable {
    /// Its index in the flattened list.
    let id: Int
    let title: String
    let link: ReadiumShared.Link
    let depth: Int
    let parent: Int?
    let hasChildren: Bool
    /// The spine item it opens, if it's in the spine.
    let readingOrderIndex: Int?
    /// It opens its spine item at the top (its link has no `#fragment`), as a chapter does; a section doesn't.
    let opensWholeItem: Bool

    /// A table of contents beyond this is cut short: no real book has one, and a hostile one shouldn't stall the
    /// reader.
    static let maxEntries = 5_000
    static let maxTitleLength = 200
    /// Counting a table's levels stops here; Readium has already parsed it, so this only bounds the time.
    private static let maxCounted = 1_000_000

    /// Flattens the table in reading order, without recursion (a hostile book could nest it very deep). A table
    /// over `maxEntries` loses its deepest levels first, so the end of the book is still listed (P5.8).
    static func flatten(_ links: [ReadiumShared.Link], spine: SpineIndex) -> [ContentsEntry] {
        let deepest = deepestLevelThatFits(links)
        var entries: [ContentsEntry] = []
        var stack: [(link: ReadiumShared.Link, depth: Int, parent: Int?)] = links.reversed().map { ($0, 0, nil) }
        while let next = stack.popLast(), entries.count < maxEntries {
            let id = entries.count
            let url = next.link.url()
            let showsChildren = next.depth < deepest && !next.link.children.isEmpty
            entries.append(
                ContentsEntry(
                    id: id,
                    title: TextSnippet.make(next.link.title, maxLength: maxTitleLength)
                        ?? String(localized: "Untitled"),
                    link: next.link,
                    depth: next.depth,
                    parent: next.parent,
                    hasChildren: showsChildren,
                    readingOrderIndex: spine.index(of: url),
                    opensWholeItem: url.removingFragment().string == url.string
                )
            )
            if showsChildren {
                stack.append(contentsOf: next.link.children.reversed().map { ($0, next.depth + 1, id) })
            }
        }
        return entries
    }

    /// The deepest level (0 is the top) that fits in `maxEntries` with every level above it.
    static func deepestLevelThatFits(_ links: [ReadiumShared.Link]) -> Int {
        var perLevel: [Int] = []
        var stack: [(link: ReadiumShared.Link, depth: Int)] = links.map { ($0, 0) }
        var counted = 0
        while let next = stack.popLast(), counted < maxCounted {
            counted += 1
            if next.depth == perLevel.count { perLevel.append(0) }
            perLevel[next.depth] += 1
            stack.append(contentsOf: next.link.children.map { ($0, next.depth + 1) })
        }
        var total = 0
        for (depth, count) in perLevel.enumerated() {
            total += count
            if total > maxEntries { return max(depth - 1, 0) }
        }
        return Int.max
    }

    /// The entry for a spine item: the latest spine item at or before it, so a part of the book that isn't in the
    /// table belongs to the chapter before it. Of that item's entries, the deepest that opens it at the top (a
    /// chapter rather than the part it starts), or else the first.
    static func current(in entries: [ContentsEntry], readingOrderIndex: Int?) -> ID? {
        guard let readingOrderIndex else { return nil }
        var best: ContentsEntry?
        for entry in entries {
            guard let index = entry.readingOrderIndex, index <= readingOrderIndex else { continue }
            guard let current = best, let currentIndex = current.readingOrderIndex else {
                best = entry
                continue
            }
            if index != currentIndex {
                if index > currentIndex { best = entry }
            } else if entry.opensWholeItem
                && (!current.opensWholeItem || entry.depth > current.depth)
            {
                best = entry
            }
        }
        return best?.id
    }

    /// The entries above this one.
    static func ancestors(of id: ID?, in entries: [ContentsEntry]) -> Set<ID> {
        var result = Set<ID>()
        var parent = id.flatMap { entries[$0].parent }
        while let current = parent, result.insert(current).inserted {
            parent = entries[current].parent
        }
        return result
    }
}

/// Finds a book's spine item by its address, as Readium's `firstIndexWithHREF` does (the address as given, or
/// without its query and fragment), but from a dictionary made once: a long book's table of contents would
/// otherwise compare every entry with every spine item.
struct SpineIndex: Sendable {
    private let indices: [String: Int]

    init(_ readingOrder: [ReadiumShared.Link]) {
        var indices: [String: Int] = [:]
        for (index, link) in readingOrder.enumerated() {
            let key = link.url().normalized.string
            if indices[key] == nil { indices[key] = index }
        }
        self.indices = indices
    }

    func index(of href: some URLConvertible) -> Int? {
        let url = href.anyURL.normalized
        return indices[url.string] ?? indices[url.removingQuery().removingFragment().string]
    }
}

/// Finds a place in the book by total progression, from Readium's position list (about one per 1 024 characters).
enum ReaderPositions {
    /// The last position at or before `value`, or the first.
    static func locator(in positions: [Locator], atProgression value: Double) -> Locator? {
        guard !positions.isEmpty else { return nil }
        var low = 0
        var high = positions.count - 1
        var found = 0
        while low <= high {
            let mid = (low + high) / 2
            if (positions[mid].locations.totalProgression ?? 0) <= value {
                found = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return positions[found]
    }
}

// MARK: - Bookmarks (P5.5)

/// The book's bookmarks in reading order: tap one to go there, swipe to delete it.
struct ReaderBookmarksSheet: View {
    let model: ReaderModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if model.bookmarks.isEmpty {
                    ContentUnavailableView {
                        Label("No Bookmarks", systemImage: "bookmark")
                    } description: {
                        Text("Tap the bookmark button at the top of a page to mark it.").foregroundStyle(.secondaryText)
                    }
                } else {
                    List {
                        ForEach(model.bookmarks) { bookmark in
                            Button {
                                dismiss()
                                Task { await model.go(to: bookmark) }
                            } label: {
                                ReaderBookmarkRow(bookmark: bookmark)
                            }
                            .accessibilityIdentifier("reader-bookmark")
                        }
                        .onDelete { offsets in
                            let ids = offsets.map { model.bookmarks[$0].id }
                            Task { await model.deleteBookmarks(ids) }
                        }
                    }
                }
            }
            .navigationTitle("Bookmarks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    // An icon: text in the navigation bar doesn't grow with Dynamic Type, which the audit flags.
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
        }
        .tint(.accessibleAccent)
    }
}

/// A bookmark: its chapter, the text it starts at, how far through the book, and when it was made.
struct ReaderBookmarkRow: View {
    let bookmark: Bookmark

    var body: some View {
        let percent = bookmark.progression.formatted(.percent.precision(.fractionLength(0)))
        VStack(alignment: .leading, spacing: 4) {
            if let chapter = bookmark.chapterTitle {
                Text(verbatim: chapter).font(.headline)
            } else {
                Text("Bookmark").font(.headline)
            }
            if let snippet = bookmark.textSnippet {
                Text(verbatim: snippet)
                    .font(.subheadline)
                    .foregroundStyle(.secondaryText)
                    .lineLimit(2)
            }
            Text("\(percent) · \(bookmark.createdAt, format: .relative(presentation: .named))")
                .font(.footnote)
                .foregroundStyle(.secondaryText)
        }
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Contents (P5.6)

/// The book's table of contents, nested and indented, with the current chapter highlighted and scrolled to. Deep
/// tables open collapsed, except around the current chapter.
struct ReaderContentsSheet: View {
    let model: ReaderModel
    @Environment(\.dismiss) private var dismiss
    @State private var expanded: Set<ContentsEntry.ID>

    /// Tables up to this size open fully expanded.
    private static let expandAllLimit = 60

    init(model: ReaderModel) {
        self.model = model
        let entries = model.contents
        if entries.count <= Self.expandAllLimit {
            _expanded = State(initialValue: Set(entries.filter(\.hasChildren).map(\.id)))
        } else {
            _expanded = State(initialValue: ContentsEntry.ancestors(of: model.currentChapterID, in: entries))
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if model.contents.isEmpty {
                    ContentUnavailableView {
                        Label("No Contents", systemImage: "list.bullet.indent")
                    } description: {
                        Text("This book doesn't list its chapters.").foregroundStyle(.secondaryText)
                    }
                } else {
                    ScrollViewReader { proxy in
                        List(visibleEntries) { entry in
                            row(entry)
                        }
                        .onAppear {
                            if let current = model.currentChapterID { proxy.scrollTo(current, anchor: .center) }
                        }
                    }
                }
            }
            .navigationTitle("Contents")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
        }
        .tint(.accessibleAccent)
    }

    /// The entries whose parents are all expanded, in order.
    private var visibleEntries: [ContentsEntry] {
        var shown = Set<ContentsEntry.ID>()
        var visible: [ContentsEntry] = []
        for entry in model.contents {
            if let parent = entry.parent, !(shown.contains(parent) && expanded.contains(parent)) { continue }
            shown.insert(entry.id)
            visible.append(entry)
        }
        return visible
    }

    private func row(_ entry: ContentsEntry) -> some View {
        let isCurrent = entry.id == model.currentChapterID
        let isExpanded = expanded.contains(entry.id)
        return HStack {
            Button {
                dismiss()
                Task { await model.go(to: entry) }
            } label: {
                Text(verbatim: entry.title)
                    .fontWeight(isCurrent ? .semibold : .regular)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, CGFloat(min(entry.depth, 6)) * 16)
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .accessibilityAddTraits(isCurrent ? .isSelected : [])
            if entry.hasChildren {
                Button {
                    if isExpanded { expanded.remove(entry.id) } else { expanded.insert(entry.id) }
                } label: {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.forward")
                        .foregroundStyle(.secondaryText)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(
                    isExpanded ? Text("Collapse \(entry.title)") : Text("Expand \(entry.title)")
                )
            }
        }
        .listRowBackground(isCurrent ? SwiftUI.Color.accessibleAccent.opacity(0.12) : nil)
        .id(entry.id)
    }
}

// MARK: - Progress (P5.7)

/// The bottom bar: a slider through the book, the chapter on screen, and the percentage read. While the slider is
/// dragged, a preview shows where it would go; the book moves only when it's let go, so the web view isn't asked to
/// lay out every page on the way.
struct ReaderProgressBar: View {
    let model: ReaderModel
    @State private var dragValue: Double?

    var body: some View {
        let value = dragValue ?? model.progression
        VStack(spacing: 4) {
            Slider(
                value: Binding(get: { dragValue ?? model.progression }, set: { dragValue = $0 }),
                in: 0...1
            ) {
                Text("Reading Progress")
            } onEditingChanged: { editing in
                guard !editing, let target = dragValue else { return }
                // The model shows the target straight away, so the slider doesn't wait on the move.
                model.jump(toProgression: target)
                dragValue = nil
            }
            // A right-to-left book starts at the right, as its pages do.
            .environment(\.layoutDirection, model.readsRightToLeft ? .rightToLeft : .leftToRight)
            .disabled(!model.canJump)
            .accessibilityValue(accessibilityValue(value))
            // VoiceOver's swipe up or down moves 5% at once, straight away.
            .accessibilityAdjustableAction { direction in
                let step = direction == .increment ? 0.05 : -0.05
                let target = min(max(model.progression + step, 0), 1)
                model.jump(toProgression: target)
            }
            .accessibilityIdentifier("reader-progress-slider")
            HStack(alignment: .firstTextBaseline) {
                // The chapter wraps rather than being cut off; the percentage keeps its full width.
                if let chapter = model.currentChapterTitle {
                    Text(verbatim: chapter)
                }
                Spacer(minLength: 8)
                Text(percent(value))
                    .monospacedDigit()
                    .fixedSize()
                    .accessibilityLabel(Text("\(percent(value)) read"))
                    .accessibilityIdentifier("reader-progress")
            }
            .font(.footnote)
            .foregroundStyle(.secondaryText)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .top) {
            if let dragValue {
                preview(dragValue)
            }
        }
    }

    private func percent(_ value: Double) -> String {
        value.formatted(.percent.precision(.fractionLength(0)))
    }

    private func accessibilityValue(_ value: Double) -> Text {
        if let chapter = model.chapterTitle(atProgression: value) {
            Text("\(percent(value)), \(chapter)")
        } else {
            Text(percent(value))
        }
    }

    /// Where the slider would go: the percentage and that point's chapter, above the bar.
    private func preview(_ value: Double) -> some View {
        VStack(spacing: 2) {
            Text(percent(value)).font(.headline).monospacedDigit()
            if let chapter = model.chapterTitle(atProgression: value) {
                Text(verbatim: chapter).font(.footnote).lineLimit(2).multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(SwiftUI.Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 10))
        .shadow(radius: 4)
        .alignmentGuide(.top) { $0[.bottom] + 8 }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .accessibilityIdentifier("reader-progress-preview")
    }
}
