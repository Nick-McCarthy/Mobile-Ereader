import BookStorage
import Core
import LibraryServices
import Persistence
import SwiftUI

/// An item of a book's long-press menu (action plan P3.6, docs/UI_SPEC.md#library).
enum BookMenuCommand {
    case editDetails
    case addToCollection
    case addToSeries
    case download
    case cancelDownload
    case removeDownload
    case removeFromLibrary
}

/// What the long-press menu's items do, handed down from `LibraryView` like `openBook`.
struct BookMenuAction {
    let handler: @MainActor (Book, BookMenuCommand) -> Void

    @MainActor
    func callAsFunction(_ book: Book, _ command: BookMenuCommand) {
        handler(book, command)
    }
}

extension EnvironmentValues {
    @Entry var bookMenu = BookMenuAction { _, _ in }
}

/// The items the menu offers for a book in its current state.
struct BookMenuItems {
    let book: Book
    let status: BookFileStatus

    /// A book of a linked source that isn't on the device (or whose download failed).
    var canDownload: Bool {
        guard book.sourceId != nil, !book.isMissingFromSource else { return false }
        switch status {
        case .notDownloaded, .failed: return true
        case .downloaded, .downloading, .missingFromSource: return false
        }
    }

    var isDownloading: Bool {
        if case .downloading = status { return true }
        return false
    }

    /// A downloaded copy of a remote book. A local import's file is the book, so it has none to remove.
    var canRemoveDownload: Bool {
        book.sourceKind != .local && book.downloadState == .downloaded && book.localFilePath != nil
    }

    /// Local imports and detached books. A detached book with its file already offers *Remove Download & Book*,
    /// which does the same.
    var canRemoveFromLibrary: Bool {
        BookEditor.canRemoveFromLibrary(book) && !(book.isDetached && canRemoveDownload)
    }
}

/// Adds the long-press menu, with a larger cover as its preview, to a grid cell, list row, or collection cover.
struct BookContextMenu: ViewModifier {
    let book: Book
    let status: BookFileStatus
    let authorFormat: AuthorDisplayFormat
    let files: BookFileStore?
    @Environment(\.bookMenu) private var bookMenu

    func body(content: Content) -> some View {
        let items = BookMenuItems(book: book, status: status)
        content.contextMenu {
            Button("Edit Details", systemImage: "pencil") { bookMenu(book, .editDetails) }
            Button("Add to Collection", systemImage: "folder.badge.plus") { bookMenu(book, .addToCollection) }
            Button("Add to Series", systemImage: "books.vertical") { bookMenu(book, .addToSeries) }
            if items.canDownload {
                Button("Download", systemImage: "arrow.down.circle") { bookMenu(book, .download) }
            }
            if items.isDownloading {
                Button("Cancel Download", systemImage: "xmark.circle") { bookMenu(book, .cancelDownload) }
            }
            if items.canRemoveDownload {
                if book.isDetached {
                    Button("Remove Download & Book", systemImage: "trash", role: .destructive) {
                        bookMenu(book, .removeDownload)
                    }
                } else {
                    Button("Remove Download", systemImage: "icloud.and.arrow.up") { bookMenu(book, .removeDownload) }
                }
            }
            if items.canRemoveFromLibrary {
                Button("Remove from Library", systemImage: "trash", role: .destructive) {
                    bookMenu(book, .removeFromLibrary)
                }
            }
        } preview: {
            BookCover(book: book, authorFormat: authorFormat, files: files)
                .frame(width: 220)
        }
    }
}

extension View {
    func bookContextMenu(
        book: Book,
        status: BookFileStatus,
        authorFormat: AuthorDisplayFormat,
        files: BookFileStore?
    ) -> some View {
        modifier(BookContextMenu(book: book, status: status, authorFormat: authorFormat, files: files))
    }
}

/// The sheet a menu item opens.
enum BookSheet: Identifiable {
    case details(Book)
    case collections(Book)
    case series(Book)

    var id: String {
        switch self {
        case .details(let book): "details-\(book.id)"
        case .collections(let book): "collections-\(book.id)"
        case .series(let book): "series-\(book.id)"
        }
    }
}

/// A removal waiting for the user to confirm it.
struct PendingRemoval: Identifiable {
    enum Kind {
        /// *Remove Download & Book* on a detached book.
        case downloadAndBook
        case fromLibrary
    }

    let id = UUID()
    let book: Book
    let kind: Kind

    var title: String {
        switch kind {
        case .downloadAndBook: String(localized: "Remove “\(book.title)” and Its Download?")
        case .fromLibrary: String(localized: "Remove “\(book.title)” from Your Library?")
        }
    }

    var message: String {
        switch kind {
        case .downloadAndBook:
            String(localized: "Its source is no longer linked, so it can't be downloaded again.")
        case .fromLibrary where book.sourceKind == .local:
            String(localized: "The book's file is deleted from this iPhone.")
        case .fromLibrary:
            String(localized: "Its source is no longer linked, so it can't be added back by syncing.")
        }
    }

    var buttonTitle: LocalizedStringKey {
        switch kind {
        case .downloadAndBook: "Remove Download & Book"
        case .fromLibrary: "Remove from Library"
        }
    }
}

/// Handles the long-press menu for the Library and Collections tabs: provides `bookMenu` to the books inside, and
/// shows the sheets, confirmations, and failures its items lead to. A download that fails uses the tap alert of
/// `BookOpeningHost`.
struct BookMenuHost: ViewModifier {
    @Binding var openFailure: OpenFailure?
    @Environment(\.appEnvironment) private var environment
    @State private var bookSheet: BookSheet?
    @State private var removal: PendingRemoval?
    @State private var menuFailure: String?

    func body(content: Content) -> some View {
        content
            .environment(\.bookMenu, BookMenuAction { book, command in handle(command, for: book) })
            .sheet(item: $bookSheet) { sheet in sheetView(sheet) }
            .confirmationDialog(
                removal?.title ?? "",
                isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
                titleVisibility: .visible,
                presenting: removal
            ) { removal in
                Button(removal.buttonTitle, role: .destructive) { Task { await remove(removal) } }
                Button("Cancel", role: .cancel) {}
            } message: { removal in
                Text(removal.message)
            }
            .alert(
                "Couldn't Change the Book",
                isPresented: Binding(get: { menuFailure != nil }, set: { if !$0 { menuFailure = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(menuFailure ?? "")
            }
    }

    @ViewBuilder
    private func sheetView(_ sheet: BookSheet) -> some View {
        switch sheet {
        case .details(let book): BookDetailsSheet(book: book)
        case .collections(let book): BookCollectionsSheet(book: book)
        case .series(let book): BookSeriesSheet(book: book)
        }
    }

    /// A long-press menu item (P3.6). Sheets and confirmations show here; the rest happens at once.
    private func handle(_ command: BookMenuCommand, for book: Book) {
        guard let environment else { return }
        switch command {
        case .editDetails: bookSheet = .details(book)
        case .addToCollection: bookSheet = .collections(book)
        case .addToSeries: bookSheet = .series(book)
        case .download:
            Task {
                if let reason = await environment.opener.download(book.id) {
                    openFailure = OpenFailure(title: book.title, reason: reason)
                }
            }
        case .cancelDownload:
            Task { await environment.downloads.cancel(book.id) }
        case .removeDownload where book.isDetached:
            // Its only copy: the book goes too, so ask first.
            removal = PendingRemoval(book: book, kind: .downloadAndBook)
        case .removeDownload:
            Task {
                do {
                    try await environment.downloads.removeDownload(book.id)
                } catch {
                    menuFailure = String(localized: "The download of “\(book.title)” couldn't be removed. Try again.")
                }
            }
        case .removeFromLibrary:
            removal = PendingRemoval(book: book, kind: .fromLibrary)
        }
    }

    private func remove(_ removal: PendingRemoval) async {
        guard let environment else { return }
        do {
            switch removal.kind {
            case .downloadAndBook: try await environment.downloads.removeDownload(removal.book.id)
            case .fromLibrary: try await environment.editor.removeFromLibrary(removal.book.id)
            }
        } catch {
            menuFailure = String(localized: "“\(removal.book.title)” couldn't be removed. Try again.")
        }
    }
}
