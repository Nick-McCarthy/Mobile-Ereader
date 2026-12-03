import Persistence
import SwiftUI

/// Settings → *Manage Collections* / *Manage Series* (P4.2): every collection (in the user's order) or series (by
/// name) with its book count. Tapping a row renames it; swiping or long-pressing offers *Rename* and *Delete*
/// (deleting keeps the books). `+` creates one, and collections have *Reorder*. Uses the Collections tab's name
/// prompt, confirmation, and reorder sheet. See docs/UI_SPEC.md#settings.
struct ManageShelvesView: View {
    let kind: CollectionsTabMode
    @Environment(\.appEnvironment) private var environment
    @State private var collections: [CollectionShelf] = []
    @State private var series: [SeriesShelf] = []
    @State private var prompt: ShelfNamePrompt?
    @State private var deletion: ShelfDeletion?
    @State private var reordering = false

    var body: some View {
        List {
            ThemedRows {
                switch kind {
                case .collections:
                    if collections.isEmpty {
                        emptyRow("No collections yet.")
                    }
                    ForEach(collections) { shelf in
                        row(
                            name: shelf.collection.name,
                            count: shelf.books.count,
                            rename: .renameCollection(shelf.collection),
                            delete: .collection(shelf.collection)
                        )
                    }
                case .series:
                    if series.isEmpty {
                        emptyRow("No series yet.")
                    }
                    ForEach(series) { shelf in
                        row(
                            name: shelf.series.name,
                            count: shelf.entries.count,
                            rename: .renameSeries(shelf.series),
                            delete: .series(shelf.series)
                        )
                    }
                }
            }
        }
        .themedScreen()
        // The default large title: the audit reports an inline title this long as clipped at large sizes.
        .navigationTitle(title)
        .toolbar { toolbar }
        .sheet(isPresented: $reordering) {
            ReorderCollectionsSheet(collections: collections.map(\.collection))
        }
        .modifier(ShelfEditing(prompt: $prompt, deletion: $deletion))
        .task(id: kind) { await observe() }
    }

    private var title: LocalizedStringKey {
        switch kind {
        case .collections: "Manage Collections"
        case .series: "Manage Series"
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            switch kind {
            case .collections:
                if collections.count > 1 {
                    Button("Reorder", systemImage: "arrow.up.arrow.down") { reordering = true }
                }
                Button("New Collection", systemImage: "plus") { prompt = .newCollection }
            case .series:
                Button("New Series", systemImage: "plus") { prompt = .newSeries }
            }
        }
    }

    private func emptyRow(_ text: LocalizedStringKey) -> some View {
        Text(text).foregroundStyle(.secondaryText)
    }

    /// One VoiceOver element, "Le Guin, 2 books", that renames on activation and offers *Delete* as an action.
    private func row(name: String, count: Int, rename: ShelfNamePrompt, delete: ShelfDeletion) -> some View {
        Button {
            prompt = rename
        } label: {
            HStack(alignment: .firstTextBaseline) {
                Text(name)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(BookCount.text(count))
                    .font(.subheadline)
                    .foregroundStyle(.secondaryText)
            }
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(BookCount.text(count))")
        .accessibilityHint(String(localized: "Renames it."))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("manage-row")
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Delete", systemImage: "trash", role: .destructive) { deletion = delete }
        }
        .contextMenu {
            Button("Rename", systemImage: "pencil") { prompt = rename }
            Button("Delete", systemImage: "trash", role: .destructive) { deletion = delete }
        }
    }

    private func observe() async {
        guard let repositories = environment?.repositories else { return }
        do {
            switch kind {
            case .collections:
                for try await latest in repositories.collections.observeShelves() {
                    collections = latest
                }
            case .series:
                for try await latest in repositories.series.observeShelves() {
                    series = latest
                }
            }
        } catch {
            collections = []
            series = []
        }
    }
}
