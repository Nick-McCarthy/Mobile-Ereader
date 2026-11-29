import Persistence
import SwiftUI

/// A name the Collections tab asks for: a new collection or series, or a new name for one.
enum ShelfNamePrompt: Identifiable {
    case newCollection
    case newSeries
    case renameCollection(BookCollection)
    case renameSeries(Series)

    var id: String {
        switch self {
        case .newCollection: "new-collection"
        case .newSeries: "new-series"
        case .renameCollection(let collection): "collection-\(collection.id)"
        case .renameSeries(let series): "series-\(series.id)"
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .newCollection: "New Collection"
        case .newSeries: "New Series"
        case .renameCollection: "Rename Collection"
        case .renameSeries: "Rename Series"
        }
    }

    var buttonTitle: LocalizedStringKey {
        switch self {
        case .newCollection, .newSeries: "Create"
        case .renameCollection, .renameSeries: "Rename"
        }
    }

    /// The text field's starting value.
    var initialName: String {
        switch self {
        case .newCollection, .newSeries: ""
        case .renameCollection(let collection): collection.name
        case .renameSeries(let series): series.name
        }
    }

    fileprivate var isCollection: Bool {
        switch self {
        case .newCollection, .renameCollection: true
        case .newSeries, .renameSeries: false
        }
    }
}

/// A collection or series about to be deleted, once the user confirms. Its books stay in the library.
enum ShelfDeletion: Identifiable {
    case collection(BookCollection)
    case series(Series)

    var id: String {
        switch self {
        case .collection(let collection): "collection-\(collection.id)"
        case .series(let series): "series-\(series.id)"
        }
    }

    var name: String {
        switch self {
        case .collection(let collection): collection.name
        case .series(let series): series.name
        }
    }

    var buttonTitle: LocalizedStringKey {
        switch self {
        case .collection: "Delete Collection"
        case .series: "Delete Series"
        }
    }
}

/// The Collections tab's name prompt, delete confirmation, and failure alert, and the repository calls behind
/// them (P4.1). Names are trimmed; an empty or duplicate name (ignoring case) is explained rather than saved.
struct ShelfEditing: ViewModifier {
    @Binding var prompt: ShelfNamePrompt?
    @Binding var deletion: ShelfDeletion?
    @Environment(\.appEnvironment) private var environment
    @State private var name = ""
    @State private var failure: String?

    func body(content: Content) -> some View {
        content
            .alert(
                prompt?.title ?? "",
                isPresented: Binding(get: { prompt != nil }, set: { if !$0 { prompt = nil } }),
                presenting: prompt
            ) { prompt in
                TextField("Name", text: $name)
                Button("Cancel", role: .cancel) {}
                Button(prompt.buttonTitle) { Task { await save(prompt) } }
            }
            .onChange(of: prompt?.id) {
                if let prompt { name = prompt.initialName }
            }
            .confirmationDialog(
                deletion.map { String(localized: "Delete “\($0.name)”?") } ?? "",
                isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }),
                titleVisibility: .visible,
                presenting: deletion
            ) { deletion in
                Button(deletion.buttonTitle, role: .destructive) { Task { await delete(deletion) } }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Its books stay in your library.")
            }
            .alert(
                "Couldn't Save",
                isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(failure ?? "")
            }
    }

    private func save(_ prompt: ShelfNamePrompt) async {
        guard let repositories = environment?.repositories else { return }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            switch prompt {
            case .newCollection: _ = try await repositories.collections.createCollection(named: name)
            case .newSeries: _ = try await repositories.series.createSeries(named: name)
            case .renameCollection(let collection):
                try await repositories.collections.renameCollection(id: collection.id, to: name)
            case .renameSeries(let series): try await repositories.series.renameSeries(id: series.id, to: name)
            }
        } catch RepositoryError.emptyName {
            failure = String(localized: "Enter a name.")
        } catch RepositoryError.duplicateName {
            if prompt.isCollection {
                failure = String(localized: "There's already a collection named “\(name)”.")
            } else {
                failure = String(localized: "There's already a series named “\(name)”.")
            }
        } catch {
            failure = String(localized: "“\(name)” couldn't be saved. Try again.")
        }
    }

    private func delete(_ deletion: ShelfDeletion) async {
        guard let repositories = environment?.repositories else { return }
        do {
            switch deletion {
            case .collection(let collection): try await repositories.collections.deleteCollection(id: collection.id)
            case .series(let series): try await repositories.series.deleteSeries(id: series.id)
            }
        } catch {
            failure = String(localized: "“\(deletion.name)” couldn't be deleted. Try again.")
        }
    }
}
