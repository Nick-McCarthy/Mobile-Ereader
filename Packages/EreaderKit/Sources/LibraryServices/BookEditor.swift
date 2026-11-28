import BookStorage
import Core
import EPUBMetadata
import Foundation
import Persistence

/// The fields of the Edit Details sheet (action plan P3.6, docs/UI_SPEC.md#library). Placeholders show as empty.
public struct BookDetails: Equatable, Sendable {
    public var title: String
    public var author: String
    /// How `author` is written: First Last, Last, First, or `unknown` for a name that shouldn't be split.
    public var authorFormat: AuthorStoredFormat
    /// "YYYY", "YYYY-MM", or "YYYY-MM-DD"; empty for none.
    public var publicationDate: String

    public init(title: String, author: String, authorFormat: AuthorStoredFormat, publicationDate: String) {
        self.title = title
        self.author = author
        self.authorFormat = authorFormat
        self.publicationDate = publicationDate
    }

    public init(_ book: Book) {
        title = book.titleIsPlaceholder ? "" : book.title
        author = book.authorIsPlaceholder ? "" : book.authorRaw
        authorFormat = book.authorStoredFormat
        publicationDate = book.publicationDate ?? ""
    }
}

public enum BookEditError: Error, Equatable, Sendable {
    case bookNotFound
    /// The date isn't "YYYY", "YYYY-MM", or "YYYY-MM-DD".
    case invalidDate
    /// The picked file isn't an image the app can use (or is too large).
    case notAnImage
    /// Only local imports and detached books can be removed; a linked source's book would come back at the next
    /// sync.
    case cantRemove
}

/// Edits a book's details and cover, reverts them to the file's metadata, and removes books from the library.
/// Every edited field goes into `userEditedFields`, so sync and re-import keep it.
public struct BookEditor: Sendable {
    let books: any BookRepository
    let files: BookFileStore
    let limits: EPUBLimits

    public init(books: any BookRepository, files: BookFileStore, limits: EPUBLimits = .standard) {
        self.books = books
        self.files = files
        self.limits = limits
    }

    /// Whether *Remove from Library* applies: a local import (its file is deleted) or a detached book. A book of
    /// a linked source would be added again by the next sync, so it isn't offered.
    public static func canRemoveFromLibrary(_ book: Book) -> Bool {
        book.sourceKind == .local || book.isDetached
    }

    /// Saves the fields that differ from the book's current values and marks them edited.
    @discardableResult
    public func save(_ details: BookDetails, for bookId: Book.ID) async throws -> Book {
        guard let before = try await books.book(id: bookId) else { throw BookEditError.bookNotFound }
        // Only a changed date is checked, so a date the file wrote in another form still saves untouched.
        let dateChanged = details.publicationDate != BookDetails(before).publicationDate
        let date = try dateChanged ? Self.parseDate(details.publicationDate) : nil
        return try await update(bookId) { book in
            let current = BookDetails(book)
            var edited = Set(book.userEditedFields)
            if details.title.trimmingCharacters(in: .whitespacesAndNewlines) != current.title {
                Self.setTitle(details.title, on: &book)
                edited.insert(.title)
            }
            let author = details.author.trimmingCharacters(in: .whitespacesAndNewlines)
            if author != current.author || details.authorFormat != current.authorFormat {
                // The file's file-as described the old name, so it no longer applies.
                book.setAuthor(raw: author, fileAs: nil, storedFormat: author.isEmpty ? nil : details.authorFormat)
                edited.insert(.author)
            }
            if dateChanged, date?.isoString != book.publicationDate {
                book.publicationDate = date?.isoString
                book.publicationDateSort = date?.sortKey
                edited.insert(.publicationDate)
            }
            Self.setEdited(edited, on: &book)
        }
    }

    /// Uses a picked image as the cover, downscaled like an EPUB cover. The file's own cover is kept, for *Reset*.
    @discardableResult
    public func setCover(imageData: Data, for bookId: Book.ID) async throws -> Book {
        guard let jpeg = CoverThumbnail.make(fromUserImage: imageData, limits: limits) else {
            throw BookEditError.notAnImage
        }
        guard let book = try await books.book(id: bookId) else { throw BookEditError.bookNotFound }
        // A new name each time, so cached images of an earlier choice are never shown for this one.
        let path = try files.saveCover(jpeg, bookId: "\(book.id)-custom-\(UUID().uuidString)")
        do {
            let saved = try await update(bookId) { book in
                book.coverPath = path
                var edited = Set(book.userEditedFields)
                edited.insert(.cover)
                Self.setEdited(edited, on: &book)
            }
            removeCustomCover(of: book)
            return saved
        } catch {
            try? files.removeCover(atPath: path)
            throw error
        }
    }

    /// Goes back to the file's cover (or the placeholder if it has none).
    @discardableResult
    public func resetCover(for bookId: Book.ID) async throws -> Book {
        guard let book = try await books.book(id: bookId) else { throw BookEditError.bookNotFound }
        var found = existingOriginalCover(of: book)
        if found == nil, let metadata = await fileMetadata(of: book), let thumbnail = metadata.coverThumbnail {
            found = try? files.saveCover(thumbnail, bookId: book.id)
        }
        let original = found
        let saved = try await update(bookId) { book in
            book.coverPath = original
            var edited = Set(book.userEditedFields)
            edited.remove(.cover)
            Self.setEdited(edited, on: &book)
        }
        removeCustomCover(of: book)
        return saved
    }

    /// Drops every edit. With the EPUB on the device its metadata is read again now; otherwise the next sync
    /// refreshes the book from its source.
    @discardableResult
    public func revertToFileMetadata(for bookId: Book.ID) async throws -> Book {
        guard let book = try await books.book(id: bookId) else { throw BookEditError.bookNotFound }
        let metadata = await fileMetadata(of: book)
        var found = existingOriginalCover(of: book)
        if let thumbnail = metadata?.coverThumbnail, let saved = try? files.saveCover(thumbnail, bookId: book.id) {
            found = saved
        }
        let cover = found
        let saved = try await update(bookId) { book in
            if let metadata {
                let fresh = LocalBookImporter.makeBook(id: book.id, metadata: metadata)
                book.title = fresh.title
                book.titleSort = fresh.titleSort
                book.titleIsPlaceholder = fresh.titleIsPlaceholder
                book.authorRaw = fresh.authorRaw
                book.authorIsPlaceholder = fresh.authorIsPlaceholder
                book.authorFileAs = fresh.authorFileAs
                book.authorStoredFormat = fresh.authorStoredFormat
                book.authorGiven = fresh.authorGiven
                book.authorFamily = fresh.authorFamily
                book.publicationDate = fresh.publicationDate
                book.publicationDateSort = fresh.publicationDateSort
            } else if book.sourceId != nil {
                // A changed version makes the next sync read the metadata again.
                book.remoteVersion = nil
            }
            book.coverPath = cover
            Self.setEdited([], on: &book)
        }
        removeCustomCover(of: book)
        return saved
    }

    /// Removes a local import (deleting its file) or a detached book from the library, with its covers.
    public func removeFromLibrary(_ bookId: Book.ID) async throws {
        guard let book = try await books.book(id: bookId) else { throw BookEditError.bookNotFound }
        guard Self.canRemoveFromLibrary(book) else { throw BookEditError.cantRemove }
        try await books.deleteBook(id: bookId)
        if let path = book.localFilePath { try? files.removeBook(atPath: path) }
        if let cover = book.coverPath { try? files.removeCover(atPath: cover) }
        if let original = existingOriginalCover(of: book) { try? files.removeCover(atPath: original) }
    }

    // MARK: Helpers

    private func update(_ bookId: Book.ID, _ change: @escaping @Sendable (inout Book) -> Void) async throws -> Book {
        guard let saved = try await books.updateBook(id: bookId, change) else { throw BookEditError.bookNotFound }
        return saved
    }

    static func parseDate(_ text: String) throws -> PublicationDate? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        guard let date = PublicationDate(parsing: clean), date.isoString == clean else {
            throw BookEditError.invalidDate
        }
        return date
    }

    private static func setTitle(_ title: String, on book: inout Book) {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        book.title = clean.isEmpty ? Placeholders.title : clean
        book.titleIsPlaceholder = clean.isEmpty
        book.titleSort = TitleSortKey.make(from: book.title)
    }

    private static func setEdited(_ fields: Set<EditableBookField>, on book: inout Book) {
        book.userEditedFields = EditableBookField.allCases.filter(fields.contains)
        book.isUserEdited = !fields.isEmpty
    }

    private static func isCustomCover(_ path: String?, of book: Book) -> Bool {
        path?.hasPrefix("\(book.id)-custom-") == true
    }

    /// The cover the file came with, if it is still on the device.
    private func existingOriginalCover(of book: Book) -> String? {
        let path = "\(book.id).jpg"
        let url = files.url(forCoverPath: path)
        return FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) ? path : nil
    }

    /// Deletes the custom cover `book` had, if any (call with the book as it was before the change).
    private func removeCustomCover(of book: Book) {
        if Self.isCustomCover(book.coverPath, of: book), let path = book.coverPath {
            try? files.removeCover(atPath: path)
        }
    }

    /// The metadata of the book's EPUB, if it is on the device and readable.
    private func fileMetadata(of book: Book) async -> EPUBMetadata? {
        guard let path = book.localFilePath else { return nil }
        let url = files.url(forBookPath: path)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return nil }
        return try? await EPUBMetadataReader.read(fileAt: url, limits: limits)
    }
}
