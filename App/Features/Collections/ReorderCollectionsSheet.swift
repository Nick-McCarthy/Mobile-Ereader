import Persistence
import SwiftUI

/// *Reorder* on the Collections tab (P4.1): the collections in a list in edit mode, dragged by their handles into
/// the order the tab and the library's collections view use. Each move is saved at once. VoiceOver, Voice Control,
/// and Switch Control users get *Move Up* and *Move Down* actions instead of dragging.
struct ReorderCollectionsSheet: View {
    @State var collections: [BookCollection]
    @State private var failed = false
    @Environment(\.appEnvironment) private var environment
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ThemedRows {
                    ForEach(collections) { collection in
                        Text(collection.name)
                            .accessibilityAction(named: "Move Up") { move(collection, by: -1) }
                            .accessibilityAction(named: "Move Down") { move(collection, by: 1) }
                    }
                    .onMove { source, destination in
                        collections.move(fromOffsets: source, toOffset: destination)
                        save()
                    }
                }
            }
            .themedScreen()
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Reorder Collections")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    // An icon: text in the navigation bar doesn't grow with Dynamic Type, which the audit flags.
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
            .alert("Couldn't Save the Order", isPresented: $failed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Try moving the collection again.")
            }
        }
    }

    private func move(_ collection: BookCollection, by offset: Int) {
        guard let index = collections.firstIndex(of: collection) else { return }
        let target = index + offset
        guard collections.indices.contains(target) else { return }
        collections.swapAt(index, target)
        save()
    }

    private func save() {
        guard let repository = environment?.repositories.collections else { return }
        let ids = collections.map(\.id)
        Task {
            do {
                try await repository.reorderCollections(ids)
            } catch {
                failed = true
            }
        }
    }
}
