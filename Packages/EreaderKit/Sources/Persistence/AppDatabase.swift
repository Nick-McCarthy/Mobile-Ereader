import Core
import Foundation
import GRDB

/// The app's SQLite database (action plan P1.1). Schema: docs/DATA_MODEL.md.
///
/// Feature code should go through the repositories (P1.2) rather than using `writer` directly.
public struct AppDatabase: Sendable {
    /// Read and write access to the database.
    public let writer: any DatabaseWriter

    /// Wraps `writer` and applies every pending migration.
    public init(_ writer: any DatabaseWriter) throws {
        self.writer = writer
        try Self.migrator.migrate(writer)
    }

    /// All schema migrations, in order. Append new ones; never edit a migration that has shipped.
    public static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        Schema.registerMigrations(in: &migrator)
        return migrator
    }

    /// Connection settings shared by every database the app opens.
    public static func makeConfiguration() -> Configuration {
        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        configuration.label = "EreaderDatabase"
        return configuration
    }

    /// An empty in-memory database, for tests and previews.
    public static func inMemory() throws -> AppDatabase {
        try AppDatabase(DatabaseQueue(configuration: makeConfiguration()))
    }

    /// Opens (creating if needed) the database file at `url`, with Data Protection applied.
    public static func onDisk(at url: URL) throws -> AppDatabase {
        try FileProtection.createDirectory(at: url.deletingLastPathComponent())
        let pool = try DatabasePool(path: url.path(percentEncoded: false), configuration: makeConfiguration())
        // The write-ahead log and shared-memory files hold rows too, and are created in a directory (Application
        // Support) that already existed, so they don't inherit a class from it (P6.1).
        let path = url.path(percentEncoded: false)
        try FileProtection.applyIfPresent(to: [
            url,
            URL(filePath: path + "-wal"),
            URL(filePath: path + "-shm"),
        ])
        return try AppDatabase(pool)
    }

    /// Deletes every row the app stored (books, positions, bookmarks, collections, series, comics, sources, and the
    /// search index) in one transaction, keeping the schema, so open observations see an empty library rather than an
    /// error. Then compacts the file, so the deleted rows can't be recovered from it. For *Delete All App Data*
    /// (P4.4, audit F2-G2).
    public func eraseAllData() async throws {
        try await writer.writeWithoutTransaction { db in
            try db.inTransaction {
                for table in [
                    "reading_position", "bookmark", "collection_book", "series_book", "book", "collection", "series",
                    "library_source", "book_fts", "comic_chapter", "comic", "comic_source",
                ] {
                    try db.execute(sql: "DELETE FROM \(table)")
                }
                // FTS5 records deletions as markers and keeps the old terms in its index until a merge. Rebuilding
                // from the (now empty) table drops them, so VACUUM can then clear the pages.
                try db.execute(sql: "INSERT INTO book_fts(book_fts) VALUES('rebuild')")
                return .commit
            }
            // Deleted rows stay in the file's free pages and in the write-ahead log until overwritten (audit
            // F2-G2). VACUUM rebuilds the file without them; the checkpoint copies that into the database and
            // empties the log.
            try db.execute(sql: "VACUUM")
            if try String.fetchOne(db, sql: "PRAGMA journal_mode") == "wal" {
                try db.checkpoint(.truncate)
            }
        }
    }

    /// `Application Support/Database/library.sqlite`. See docs/ARCHITECTURE.md#file-storage-on-device.
    public static func defaultURL() throws -> URL {
        try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Database", isDirectory: true)
            .appendingPathComponent("library.sqlite")
    }
}
