import Persistence
import SwiftUI

/// The long-press menu's *Add to Collection* (P3.6): every collection with a checkmark on those holding the book;
/// tapping one adds or removes the book at once. *New Collection…* creates one with the book in it.
/// See docs/UI_SPEC.md#library.
struct BookCollectionsSheet: View {
    let book: Book
    @State private var collections: [BookCollection] = []
    @State private var memberOf: Set<BookCollection.ID> = []
    @State private var naming = false
    @State private var newName = ""
    @State private var errorMessage: String?
    @Environment(\.appEnvironment) private var environment
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ThemedRows {
                    Section {
                        if collections.isEmpty {
                            Text("No collections yet.")
                                .foregroundStyle(.secondaryText)
                        }
                        ForEach(collections) { collection in
                            CheckmarkRow(title: collection.name, isChecked: memberOf.contains(collection.id)) {
                                Task { await toggle(collection) }
                            }
                        }
                    }
                    Section {
                        // Text only: with an icon, the audit reports the text as clipped at large sizes.
                        Button("New Collection…") {
                            newName = ""
                            naming = true
                        }
                    }
                }
            }
            .themedScreen()
            .navigationTitle("Add to Collection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    // An icon: text in the navigation bar doesn't grow with Dynamic Type, which the audit flags.
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
            .alert("New Collection", isPresented: $naming) {
                TextField("Name", text: $newName)
                Button("Cancel", role: .cancel) {}
                Button("Create") { Task { await create() } }
            } message: {
                Text("“\(book.title)” is added to it.")
            }
            .alert(
                "Couldn't Change Collections",
                isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .accessibleTint()
        .task {
            guard let repository = environment?.repositories.collections else { return }
            let containing = (try? await repository.collections(containing: book.id)) ?? []
            memberOf = Set(containing.map(\.id))
            do {
                for try await latest in repository.observeCollections() {
                    collections = latest
                }
            } catch {
                collections = []
            }
        }
    }

    private func toggle(_ collection: BookCollection) async {
        guard let repository = environment?.repositories.collections else { return }
        do {
            if memberOf.contains(collection.id) {
                try await repository.removeBook(book.id, fromCollection: collection.id)
                memberOf.remove(collection.id)
            } else {
                try await repository.addBook(book.id, toCollection: collection.id)
                memberOf.insert(collection.id)
            }
        } catch {
            errorMessage = String(localized: "“\(collection.name)” couldn't be changed. Try again.")
        }
    }

    private func create() async {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let repository = environment?.repositories.collections else { return }
        do {
            let collection = try await repository.createCollection(named: name)
            try await repository.addBook(book.id, toCollection: collection.id)
            memberOf.insert(collection.id)
        } catch {
            errorMessage = String(localized: "The collection “\(name)” couldn't be created. Try again.")
        }
    }
}

/// A row that reads as its title, with a checkmark when chosen; VoiceOver hears it as a selected button.
struct CheckmarkRow: View {
    let title: String
    let isChecked: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "checkmark")
                    .fontWeight(.semibold)
                    .foregroundStyle(.accessibleAccent)
                    .opacity(isChecked ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(isChecked ? .isSelected : [])
    }
}
