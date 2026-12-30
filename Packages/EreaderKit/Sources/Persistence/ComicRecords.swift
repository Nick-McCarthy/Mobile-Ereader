import Core
import Foundation
import GRDB

/// A comic (`comic` table): one folder of chapters under a linked comics folder. See docs/COMICS.md.
public struct Comic: Codable, Equatable, Identifiable, Hashable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "comic"

    public var id: String
    /// Never `.local`: comics only come from linked folders.
    public var sourceKind: SourceKind
    /// The `comic_source` row, or nil once that source is unlinked and only downloaded chapters are left.
    public var sourceId: String?
    /// `ComicPath.folderKey`: unique within a source.
    public var folderKey: String
    public var title: String
    public var titleSort: String
    /// Relative to `Caches/Covers`.
    public var coverPath: String?
    /// The chapter and version the cover was read from (`ComicChapter.coverVersion`), so it's read again when they
    /// change.
    public var coverVersion: String?
    public var dateAdded: Date
    public var lastOpenedAt: Date?

    public init(
        id: String = UUID().uuidString,
        sourceKind: SourceKind,
        sourceId: String?,
        folderKey: String,
        title: String,
        dateAdded: Date
    ) {
        self.id = id
        self.sourceKind = sourceKind
        self.sourceId = sourceId
        self.folderKey = folderKey
        self.title = title
        self.titleSort = TitleSortKey.make(from: title)
        self.dateAdded = dateAdded
    }

    public var isDetached: Bool { sourceId == nil }
}

/// A chapter of a comic (`comic_chapter` table): one CBZ file.
public struct ComicChapter: Codable, Equatable, Identifiable, Hashable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "comic_chapter"

    public var id: String
    public var comicId: String
    public var remoteId: String
    public var remotePath: String
    public var remoteVersion: String
    public var remoteModifiedAt: Date?
    public var fileSize: Int64?
    public var title: String
    /// Relative to Application Support. Nil when it isn't downloaded.
    public var localFilePath: String?
    /// The `remoteVersion` the downloaded file is.
    public var localFileVersion: String?
    public var isMissingFromSource = false
    /// Read to the end at least once.
    public var isRead = false
    /// How far down the chapter the reader is (0…1).
    public var progression: Double = 0
    /// A serialised Readium `Locator`.
    public var locatorJSON: String?
    public var lastOpenedAt: Date?

    public init(
        id: String = UUID().uuidString,
        comicId: String,
        remoteId: String,
        remotePath: String,
        remoteVersion: String,
        title: String
    ) {
        self.id = id
        self.comicId = comicId
        self.remoteId = remoteId
        self.remotePath = remotePath
        self.remoteVersion = remoteVersion
        self.title = title
    }

    public var isDownloaded: Bool { localFilePath != nil }

    /// Downloaded, but the file has changed in its source since.
    public var isDownloadStale: Bool { isDownloaded && localFileVersion != remoteVersion }

    /// Whether the app lists the chapter: one that left its folder is kept only while a downloaded copy can be read.
    public var isListed: Bool { isDownloaded || !isMissingFromSource }

    /// What `Comic.coverVersion` is while this chapter's first page is the cover.
    public var coverVersion: String { "\(remoteId)@\(remoteVersion)" }

    /// Chapters in reading order: by title, as the Files app sorts names.
    public static func inOrder(_ chapters: [ComicChapter]) -> [ComicChapter] {
        chapters.sorted { lhs, rhs in
            if lhs.title == rhs.title { return lhs.remoteId < rhs.remoteId }
            return ComicPath.isOrderedBefore(lhs.title, rhs.title)
        }
    }
}

/// A comic as the Comics tab lists it.
public struct ComicSummary: Equatable, Identifiable, Hashable, Sendable {
    public var comic: Comic
    public var chapterCount: Int
    public var readCount: Int
    public var downloadedCount: Int

    public init(comic: Comic, chapterCount: Int, readCount: Int = 0, downloadedCount: Int = 0) {
        self.comic = comic
        self.chapterCount = chapterCount
        self.readCount = readCount
        self.downloadedCount = downloadedCount
    }

    public var id: Comic.ID { comic.id }
}

/// A comic with the chapters the app lists, in reading order.
public struct ComicDetail: Equatable, Sendable {
    public var comic: Comic
    public var chapters: [ComicChapter]

    public init(comic: Comic, chapters: [ComicChapter]) {
        self.comic = comic
        self.chapters = chapters
    }
}

/// How the Comics tab is sorted.
public enum ComicSortOrder: String, CaseIterable, Sendable {
    /// Most recent first; comics never opened come after, by title.
    case recentlyViewed
    case title
    /// Newest first.
    case dateAdded
}

extension Sequence where Element == ComicSummary {
    /// The comics whose title contains `searchText` (ignoring case and accents), sorted. `reversed` turns the order
    /// round, except that comics never opened stay last.
    public func arranged(by sort: ComicSortOrder, reversed: Bool = false, searchText: String = "") -> [ComicSummary] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = filter { summary in
            query.isEmpty
                || summary.comic.title.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        let byTitle = matches.sorted { lhs, rhs in
            if lhs.comic.titleSort == rhs.comic.titleSort { return lhs.id < rhs.id }
            return ComicPath.isOrderedBefore(lhs.comic.titleSort, rhs.comic.titleSort)
        }
        // Swift's sort is stable, so equal dates stay in title order.
        switch sort {
        case .title:
            return reversed ? byTitle.reversed() : byTitle
        case .dateAdded:
            return byTitle.sorted { lhs, rhs in
                reversed ? lhs.comic.dateAdded < rhs.comic.dateAdded : lhs.comic.dateAdded > rhs.comic.dateAdded
            }
        case .recentlyViewed:
            return byTitle.sorted { lhs, rhs in
                switch (lhs.comic.lastOpenedAt, rhs.comic.lastOpenedAt) {
                case (let left?, let right?): reversed ? left < right : left > right
                case (_?, nil): true
                default: false
                }
            }
        }
    }
}
