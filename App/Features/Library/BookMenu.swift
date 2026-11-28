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
