import Foundation
import GRDB
import Persistence
import Testing

@Suite("Comics schema (v3)")
struct ComicSchemaTests {
    @Test("Updating from v2 keeps every book, source, and position, and adds the comic tables")
    func migrationKeepsData() throws {
        let queue = try DatabaseQueue()
        try AppDatabase.migrator.migrate(queue, upTo: "v2: downloaded file version")
        try queue.write { db in
            #expect(try !db.tableExists("comic"))
            try db.execute(
                sql: "INSERT INTO library_source (id, kind, rootDisplayPath) VALUES ('src', 'dropbox', '/Books')")
            try db.execute(
                sql: """
                    INSERT INTO book (id, sourceId, sourceKind, remoteId, title, titleSort, dateAdded, downloadState)
                    VALUES ('b1', 'src', 'dropbox', 'id:1', 'Kept', 'kept', '2026-01-01', 'notDownloaded')
                    """
            )
            try db.execute(sql: "INSERT INTO reading_position (bookId, locatorJSON) VALUES ('b1', '{}')")
        }

        try AppDatabase.migrator.migrate(queue)

        try queue.read { db in
            // Read outside `#expect`: a `try` inside a macro doesn't make the closure a throwing one.
            let isComplete = try AppDatabase.migrator.hasCompletedMigrations(db)
            let title = try String.fetchOne(db, sql: "SELECT title FROM book WHERE sourceId = 'src'")
            let positions = try Int.fetchOne(db, sql: "SELECT count(*) FROM reading_position")
            #expect(isComplete)
            #expect(title == "Kept")
            #expect(positions == 1)
            for table in ["comic_source", "comic", "comic_chapter"] {
                let count = try Int.fetchOne(db, sql: "SELECT count(*) FROM \(table)")
                #expect(count == 0)
            }
        }
    }

    @Test("Erasing all data empties the comic tables")
    func erase() async throws {
        let database = try AppDatabase.inMemory()
        try await database.writer.write { db in
            try db.execute(sql: "INSERT INTO comic_source (id, kind) VALUES ('src', 'dropbox')")
            try db.execute(
                sql: """
                    INSERT INTO comic (id, sourceKind, sourceId, folderKey, title, titleSort, dateAdded)
                    VALUES ('c1', 'dropbox', 'src', 'a', 'A', 'a', '2026-01-01')
                    """
            )
            try db.execute(
                sql: """
                    INSERT INTO comic_chapter (id, comicId, remoteId, remotePath, remoteVersion, title)
                    VALUES ('ch1', 'c1', 'id:1', '/A/1.cbz', 'v1', '1')
                    """
            )
        }
        try await database.eraseAllData()
        try await database.writer.read { db in
            for table in ["comic_source", "comic", "comic_chapter"] {
                let count = try Int.fetchOne(db, sql: "SELECT count(*) FROM \(table)")
                #expect(count == 0, "\(table) not erased")
            }
        }
    }
}
