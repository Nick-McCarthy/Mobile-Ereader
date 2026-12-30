import Core
import Foundation
import GRDB

/// A CBZ file a sync listed, placed in its comic.
public struct ListedChapter: Equatable, Sendable {
    public var remoteId: String
    public var remotePath: String
    public var remoteVersion: String
    public var remoteModifiedAt: Date?
    public var fileSize: Int64?
    public var place: ComicPath

    public init(
        remoteId: String,
        remotePath: String,
        remoteVersion: String,
        remoteModifiedAt: Date? = nil,
        fileSize: Int64? = nil,
        place: ComicPath
    ) {
        self.remoteId = remoteId
        self.remotePath = remotePath
        self.remoteVersion = remoteVersion
        self.remoteModifiedAt = remoteModifiedAt
        self.fileSize = fileSize
        self.place = place
    }
}

/// What a sync found in one comics folder.
public struct ComicListing: Equatable, Sendable {
    /// Every chapter is in `chapters`, so one that isn't has left the folder. Otherwise only `removed` have.
    public var isFull: Bool
    public var chapters: [ListedChapter]
    public var removed: Set<String>

    public init(isFull: Bool, chapters: [ListedChapter], removed: Set<String> = []) {
        self.isFull = isFull
        self.chapters = chapters
        self.removed = removed
    }
}

/// A comic whose cover has to be read, from its first chapter.
public struct ComicCoverJob: Equatable, Sendable {
    public var comic: Comic
    public var chapter: ComicChapter

    public init(comic: Comic, chapter: ComicChapter) {
        self.comic = comic
        self.chapter = chapter
    }
}

/// What unlinking a comics folder did.
public struct ComicUnlinkChanges: Equatable, Sendable {
    /// Comics removed because none of their chapters was downloaded.
    public var removedComics: [Comic] = []
    /// Chapters removed because they weren't downloaded.
    public var removedChapters = 0
    /// Downloaded chapters that stay. Each one's file is now its only copy.
    public var detached: [ComicChapter] = []

    public init() {}
}

/// A downloaded chapter, for Settings › Storage and the launch check.
public struct DownloadedChapter: Equatable, Sendable {
    public var chapter: ComicChapter
    /// Its comic's source was unlinked, so the chapter can't be downloaded again.
    public var isDetached: Bool

    public init(chapter: ComicChapter, isDetached: Bool) {
        self.chapter = chapter
        self.isDetached = isDetached
    }
}

/// Comics and their chapters. Their linked folders are in `DatabaseRepositories.comicSources`.
public protocol ComicRepository: Sendable {
    /// Every comic with a chapter to list, in no particular order (`arranged(by:)` sorts them).
    func observeComics() -> AsyncThrowingStream<[ComicSummary], any Error>
    /// The comic and its listed chapters, or nil once it's gone.
    func observeComic(id: Comic.ID) -> AsyncThrowingStream<ComicDetail?, any Error>
    func observeDownloads() -> AsyncThrowingStream<[DownloadedChapter], any Error>
    func comic(id: Comic.ID) async throws -> Comic?
    func chapter(id: ComicChapter.ID) async throws -> ComicChapter?
    func chapters(inSource sourceId: LibrarySource.ID) async throws -> [ComicChapter]
    func downloads() async throws -> [DownloadedChapter]

    /// Brings the source's comics in line with a listing, in one transaction. New chapters are added; ones that left
    /// are flagged, not deleted; a comic left without chapters is deleted. A comic detached from the same service
    /// whose folder is listed again is attached again, with its progress. Returns the downloaded chapters that were
    /// re-attached. Does nothing if the source is no longer linked.
    func applyListing(
        _ listing: ComicListing,
        source: LibrarySource,
        at date: Date
    ) async throws -> [ComicChapter]
    /// The source's comics whose cover isn't their first chapter's current one.
    func comicsNeedingCover(inSource sourceId: LibrarySource.ID) async throws -> [ComicCoverJob]
    /// Records a cover read (nil: the chapter has no usable first page, so the old cover, if any, stays).
    /// Returns the cover file it replaced. Throws `RepositoryError.comicNotFound` if the comic is gone.
    func saveCover(_ coverPath: String?, version: String, forComic id: Comic.ID) async throws -> String?

    /// Records a finished download. Returns nil if the chapter is gone.
    func saveDownload(_ chapterId: ComicChapter.ID, path: String, version: String) async throws -> ComicChapter?
    /// Forgets a downloaded file. A detached chapter is deleted, and its comic with its last chapter; returns the
    /// comic then deleted.
    func removeDownload(_ chapterId: ComicChapter.ID) async throws -> Comic?

    /// Marks the chapter and its comic as opened.
    func markOpened(_ chapterId: ComicChapter.ID, at date: Date) async throws
    func savePosition(_ chapterId: ComicChapter.ID, locatorJSON: String, progression: Double) async throws
    /// Forgets where the reader was in the chapter, so it opens at its top.
    func clearPosition(_ chapterId: ComicChapter.ID) async throws
    /// Marking a chapter unread also forgets where the reader was in it.
    func setRead(_ isRead: Bool, chapters: [ComicChapter.ID]) async throws

    /// Removes the source: chapters that aren't downloaded go, downloaded ones stay detached. Books aren't touched.
    func unlinkSource(id: LibrarySource.ID) async throws -> ComicUnlinkChanges
}

public struct DatabaseComicRepository: ComicRepository {
    let database: AppDatabase

    public init(database: AppDatabase) {
        self.database = database
    }

    // MARK: Reading

    public func observeComics() -> AsyncThrowingStream<[ComicSummary], any Error> {
        database.observe { db in
            let comics = try Comic.fetchAll(db)
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT comicId, count(*) AS chapters, sum(isRead) AS read, count(localFilePath) AS downloaded
                    FROM comic_chapter
                    WHERE localFilePath IS NOT NULL OR NOT isMissingFromSource
                    GROUP BY comicId
                    """
            )
            let counts = Dictionary(rows.map { ($0["comicId"] as String, $0) }, uniquingKeysWith: { first, _ in first })
            return comics.compactMap { comic in
                counts[comic.id].map { row in
                    ComicSummary(
                        comic: comic,
                        chapterCount: row["chapters"],
                        readCount: row["read"],
                        downloadedCount: row["downloaded"]
                    )
                }
            }
        }
    }

    public func observeComic(id: Comic.ID) -> AsyncThrowingStream<ComicDetail?, any Error> {
        database.observe { db in
            guard let comic = try Comic.fetchOne(db, key: id) else { return nil }
            let chapters = try Self.chapters(ofComic: id, in: db).filter(\.isListed)
            return ComicDetail(comic: comic, chapters: ComicChapter.inOrder(chapters))
        }
    }

    public func observeDownloads() -> AsyncThrowingStream<[DownloadedChapter], any Error> {
        database.observe { db in try Self.downloads(in: db) }
    }

    public func comic(id: Comic.ID) async throws -> Comic? {
        try await database.writer.read { db in try Comic.fetchOne(db, key: id) }
    }

    public func chapter(id: ComicChapter.ID) async throws -> ComicChapter? {
        try await database.writer.read { db in try ComicChapter.fetchOne(db, key: id) }
    }

    public func chapters(inSource sourceId: LibrarySource.ID) async throws -> [ComicChapter] {
        try await database.writer.read { db in try Self.chapters(inSource: sourceId, in: db) }
    }

    public func downloads() async throws -> [DownloadedChapter] {
        try await database.writer.read { db in try Self.downloads(in: db) }
    }

    private static func chapters(ofComic id: Comic.ID, in db: Database) throws -> [ComicChapter] {
        try ComicChapter.fetchAll(db, sql: "SELECT * FROM comic_chapter WHERE comicId = ?", arguments: [id])
    }

    private static func chapters(inSource sourceId: LibrarySource.ID, in db: Database) throws -> [ComicChapter] {
        try ComicChapter.fetchAll(
            db,
            sql: "SELECT * FROM comic_chapter WHERE comicId IN (SELECT id FROM comic WHERE sourceId = ?)",
            arguments: [sourceId]
        )
    }

    private static func downloads(in db: Database) throws -> [DownloadedChapter] {
        let detached = try String.fetchSet(db, sql: "SELECT id FROM comic WHERE sourceId IS NULL")
        return try ComicChapter.fetchAll(db, sql: "SELECT * FROM comic_chapter WHERE localFilePath IS NOT NULL")
            .map { DownloadedChapter(chapter: $0, isDetached: detached.contains($0.comicId)) }
    }

    // MARK: Sync

    public func applyListing(
        _ listing: ComicListing,
        source: LibrarySource,
        at date: Date
    ) async throws -> [ComicChapter] {
        try await database.writer.write { db in
            let isLinked = try Bool.fetchOne(
                db, sql: "SELECT EXISTS (SELECT 1 FROM comic_source WHERE id = ?)", arguments: [source.id])
            guard isLinked == true else { return [] }

            var matcher = try ComicListingMatcher(db, source: source, date: date)
            for listed in listing.chapters.sorted(by: { $0.remotePath < $1.remotePath }) {
                try matcher.apply(listed, in: db)
            }
            let listedIds = Set(listing.chapters.map(\.remoteId))
            for chapter in try Self.chapters(inSource: source.id, in: db) where !chapter.isMissingFromSource {
                let isGone =
                    listing.isFull
                    ? !listedIds.contains(chapter.remoteId) : listing.removed.contains(chapter.remoteId)
                guard isGone else { continue }
                try db.execute(
                    sql: "UPDATE comic_chapter SET isMissingFromSource = 1 WHERE id = ?", arguments: [chapter.id])
            }
            // A renamed folder's chapters moved to a new comic, leaving this one empty.
            try db.execute(
                sql: "DELETE FROM comic WHERE sourceId = ? AND id NOT IN (SELECT comicId FROM comic_chapter)",
                arguments: [source.id]
            )
            return try matcher.reattached
                .flatMap { try Self.chapters(ofComic: $0, in: db) }
                .filter(\.isDownloaded)
        }
    }

    public func comicsNeedingCover(inSource sourceId: LibrarySource.ID) async throws -> [ComicCoverJob] {
        try await database.writer.read { db in
            let comics = try Comic.fetchAll(
                db, sql: "SELECT * FROM comic WHERE sourceId = ? ORDER BY titleSort, id", arguments: [sourceId])
            let chapters = Dictionary(
                grouping: try Self.chapters(inSource: sourceId, in: db).filter { !$0.isMissingFromSource },
                by: \.comicId
            )
            return comics.compactMap { comic in
                guard let first = ComicChapter.inOrder(chapters[comic.id] ?? []).first,
                    comic.coverVersion != first.coverVersion
                else { return nil }
                return ComicCoverJob(comic: comic, chapter: first)
            }
        }
    }

    public func saveCover(_ coverPath: String?, version: String, forComic id: Comic.ID) async throws -> String? {
        try await database.writer.write { db in
            guard var comic = try Comic.fetchOne(db, key: id) else { throw RepositoryError.comicNotFound }
            let previous = comic.coverPath
            comic.coverVersion = version
            if let coverPath { comic.coverPath = coverPath }
            try comic.update(db)
            return comic.coverPath == previous ? nil : previous
        }
    }

    // MARK: Downloads

    public func saveDownload(
        _ chapterId: ComicChapter.ID,
        path: String,
        version: String
    ) async throws -> ComicChapter? {
        try await database.writer.write { db in
            guard var chapter = try ComicChapter.fetchOne(db, key: chapterId) else { return nil }
            chapter.localFilePath = path
            chapter.localFileVersion = version
            try chapter.update(db)
            return chapter
        }
    }

    public func removeDownload(_ chapterId: ComicChapter.ID) async throws -> Comic? {
        try await database.writer.write { db in
            guard var chapter = try ComicChapter.fetchOne(db, key: chapterId),
                let comic = try Comic.fetchOne(db, key: chapter.comicId)
            else { return nil }
            guard comic.isDetached else {
                chapter.localFilePath = nil
                chapter.localFileVersion = nil
                try chapter.update(db)
                return nil
            }
            try chapter.delete(db)
            guard try Self.chapters(ofComic: comic.id, in: db).isEmpty else { return nil }
            try comic.delete(db)
            return comic
        }
    }

    // MARK: Reading state

    public func markOpened(_ chapterId: ComicChapter.ID, at date: Date) async throws {
        try await database.writer.write { db in
            try db.execute(
                sql: "UPDATE comic_chapter SET lastOpenedAt = ? WHERE id = ?", arguments: [date, chapterId])
            try db.execute(
                sql: "UPDATE comic SET lastOpenedAt = ? WHERE id = (SELECT comicId FROM comic_chapter WHERE id = ?)",
                arguments: [date, chapterId]
            )
        }
    }

    public func savePosition(_ chapterId: ComicChapter.ID, locatorJSON: String, progression: Double) async throws {
        try await database.writer.write { db in
            try db.execute(
                sql: "UPDATE comic_chapter SET locatorJSON = ?, progression = ? WHERE id = ?",
                arguments: [locatorJSON, min(max(progression, 0), 1), chapterId]
            )
        }
    }

    public func clearPosition(_ chapterId: ComicChapter.ID) async throws {
        try await database.writer.write { db in
            try db.execute(
                sql: "UPDATE comic_chapter SET progression = 0, locatorJSON = NULL WHERE id = ?",
                arguments: [chapterId]
            )
        }
    }

    public func setRead(_ isRead: Bool, chapters: [ComicChapter.ID]) async throws {
        try await database.writer.write { db in
            for id in chapters {
                try db.execute(
                    sql: isRead
                        ? "UPDATE comic_chapter SET isRead = 1 WHERE id = ?"
                        : "UPDATE comic_chapter SET isRead = 0, progression = 0, locatorJSON = NULL WHERE id = ?",
                    arguments: [id]
                )
            }
        }
    }

    // MARK: Unlinking

    public func unlinkSource(id: LibrarySource.ID) async throws -> ComicUnlinkChanges {
        try await database.writer.write { db in
            var changes = ComicUnlinkChanges()
            for comic in try Comic.fetchAll(db, sql: "SELECT * FROM comic WHERE sourceId = ?", arguments: [id]) {
                var kept = 0
                for chapter in try Self.chapters(ofComic: comic.id, in: db) {
                    if chapter.isDownloaded {
                        changes.detached.append(chapter)
                        kept += 1
                    } else {
                        try chapter.delete(db)
                        changes.removedChapters += 1
                    }
                }
                if kept == 0 {
                    try comic.delete(db)
                    changes.removedComics.append(comic)
                }
            }
            // The foreign key detaches the comics that are left.
            try db.execute(sql: "DELETE FROM comic_source WHERE id = ?", arguments: [id])
            return changes
        }
    }
}

/// Places listed chapters in the source's comics, creating or re-attaching comics as needed.
private struct ComicListingMatcher {
    let source: LibrarySource
    let date: Date
    private var comics: [String: Comic]
    private var detached: [String: Comic]
    private var chapters: [String: ComicChapter]
    /// Comics attached again by this listing.
    private(set) var reattached: [Comic.ID] = []

    init(_ db: Database, source: LibrarySource, date: Date) throws {
        self.source = source
        self.date = date
        let all = try Comic.fetchAll(
            db, sql: "SELECT * FROM comic WHERE sourceKind = ?", arguments: [source.kind.rawValue])
        let byKey = { (comics: [Comic]) in
            Dictionary(comics.map { ($0.folderKey, $0) }, uniquingKeysWith: { first, _ in first })
        }
        comics = byKey(all.filter { $0.sourceId == source.id })
        detached = byKey(all.filter(\.isDetached))
        let existing = try ComicChapter.fetchAll(
            db,
            sql: "SELECT * FROM comic_chapter WHERE comicId IN (SELECT id FROM comic WHERE sourceId = ?)",
            arguments: [source.id]
        )
        chapters = Dictionary(existing.map { ($0.remoteId, $0) }, uniquingKeysWith: { first, _ in first })
    }

    mutating func apply(_ listed: ListedChapter, in db: Database) throws {
        let comic = try comic(for: listed.place, in: db)
        var chapter =
            chapters[listed.remoteId]
            ?? ComicChapter(
                comicId: comic.id,
                remoteId: listed.remoteId,
                remotePath: listed.remotePath,
                remoteVersion: listed.remoteVersion,
                title: listed.place.chapterTitle
            )
        chapter.comicId = comic.id
        chapter.remotePath = listed.remotePath
        chapter.remoteVersion = listed.remoteVersion
        chapter.remoteModifiedAt = listed.remoteModifiedAt
        chapter.fileSize = listed.fileSize
        chapter.title = listed.place.chapterTitle
        chapter.isMissingFromSource = false
        try chapter.save(db)
        chapters[listed.remoteId] = chapter
    }

    private mutating func comic(for place: ComicPath, in db: Database) throws -> Comic {
        if var comic = comics[place.folderKey] {
            if comic.title != place.comicTitle {
                comic.title = place.comicTitle
                comic.titleSort = TitleSortKey.make(from: place.comicTitle)
                try comic.update(db)
                comics[place.folderKey] = comic
            }
            return comic
        }
        if var comic = detached.removeValue(forKey: place.folderKey) {
            comic.sourceId = source.id
            comic.title = place.comicTitle
            comic.titleSort = TitleSortKey.make(from: place.comicTitle)
            try comic.update(db)
            comics[place.folderKey] = comic
            reattached.append(comic.id)
            // Its chapters are matched by id, as the source's own are.
            let kept = try ComicChapter.fetchAll(
                db, sql: "SELECT * FROM comic_chapter WHERE comicId = ?", arguments: [comic.id])
            for chapter in kept where chapters[chapter.remoteId] == nil {
                chapters[chapter.remoteId] = chapter
            }
            return comic
        }
        let comic = Comic(
            sourceKind: source.kind,
            sourceId: source.id,
            folderKey: place.folderKey,
            title: place.comicTitle,
            dateAdded: date
        )
        try comic.insert(db)
        comics[place.folderKey] = comic
        return comic
    }
}
