import Core
import CoreGraphics
import Foundation
import ImageIO

extension EPUBLimits {
    /// Limits for a comic chapter, read a page at a time: pages are bigger than an EPUB's cover, and the whole
    /// chapter is read, some of it again as the reader scrolls back.
    public static let comic: EPUBLimits = {
        var limits = EPUBLimits()
        limits.maxEntryBytes = 40 * 1024 * 1024
        limits.maxTotalBytes = .max
        limits.maxImagePixels = 100_000_000
        return limits
    }()
}

/// A page of a comic chapter: an image in the archive.
public struct ComicPage: Equatable, Sendable {
    /// Its entry in the archive. Untrusted, so it never goes into the page the reader shows.
    public let path: String
    public let mediaType: String
    /// The size it's shown at (after any EXIF rotation), in pixels.
    public let width: Int
    public let height: Int
}

public enum ComicArchiveError: Error, Equatable, Sendable {
    /// Not a ZIP archive, or no page in it is a usable image.
    case unreadable
}

/// Reads a comic chapter (a CBZ: a ZIP of page images). Every chapter is untrusted: only entries with an image's
/// extension are read, into memory, within `EPUBLimits`. See docs/COMICS.md#reading-a-chapter.
public actor ComicArchive {
    /// The image types WebKit and ImageIO both show, by file extension. No SVG: it can hold scripts.
    static let mediaTypes = [
        "jpg": "image/jpeg", "jpeg": "image/jpeg", "png": "image/png", "gif": "image/gif", "webp": "image/webp",
        "avif": "image/avif", "bmp": "image/bmp",
    ]
    /// Enough of an image to hold its size, past any EXIF data and colour profile, in nearly every file.
    private static let headerBytes = 128 * 1024

    private let archive: EPUBArchive
    private let limits: EPUBLimits
    /// The latest read. `EPUBArchive` reads one entry at a time, and the reader asks for several pages at once.
    private var lastRead: Task<Void, Never>?

    public init(fileAt url: URL, limits: EPUBLimits = .comic) async throws {
        do {
            archive = try await EPUBArchive(fileURL: url, limits: limits)
        } catch {
            throw ComicArchiveError.unreadable
        }
        self.limits = limits
    }

    /// The chapter's pages in order, with their sizes. Files that aren't usable images are left out.
    /// Throws if none is.
    public func pages() async throws -> [ComicPage] {
        var pages: [ComicPage] = []
        for path in Self.pagePaths(in: await archive.filePaths()) {
            try Task.checkCancellation()
            guard let mediaType = Self.mediaType(of: path), let size = await size(ofPageAt: path) else { continue }
            pages.append(ComicPage(path: path, mediaType: mediaType, width: size.width, height: size.height))
        }
        guard !pages.isEmpty else { throw ComicArchiveError.unreadable }
        return pages
    }

    /// The page's image file.
    public func data(for page: ComicPage) async throws -> Data {
        let archive = archive
        return try await oneAtATime { try await archive.data(at: page.path) }
    }

    /// The size from the start of the file, or, for the rare image whose size comes later, from all of it.
    private func size(ofPageAt path: String) async -> (width: Int, height: Int)? {
        let archive = archive
        let header = try? await oneAtATime { try await archive.prefix(at: path, maxBytes: Self.headerBytes) }
        guard let header else { return nil }
        if let size = Self.size(of: header, isComplete: header.count < Self.headerBytes) { return usable(size) }
        guard header.count >= Self.headerBytes,
            let whole = try? await oneAtATime({ try await archive.data(at: path) })
        else { return nil }
        guard let size = Self.size(of: whole, isComplete: true) else { return nil }
        return usable(size)
    }

    private func usable(_ size: (width: Int, height: Int)) -> (width: Int, height: Int)? {
        let pixels = size.width.multipliedReportingOverflow(by: size.height)
        return pixels.overflow || pixels.partialValue > limits.maxImagePixels ? nil : size
    }

    private func oneAtATime<Value: Sendable>(
        _ read: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        let previous = lastRead
        let task = Task {
            await previous?.value
            return try await read()
        }
        lastRead = Task { _ = try? await task.value }
        return try await task.value
    }

    /// The page images among an archive's entries, in natural order ("2.jpg" before "10.jpg"). Hidden files and the
    /// `__MACOSX` folder macOS adds hold no pages.
    static func pagePaths(in paths: [String]) -> [String] {
        paths
            .filter { path in
                let isHidden = path.split(separator: "/").contains { $0.hasPrefix(".") || $0 == "__MACOSX" }
                return !isHidden && mediaType(of: path) != nil
            }
            .sorted { lhs, rhs in
                switch lhs.localizedStandardCompare(rhs) {
                case .orderedAscending: true
                case .orderedDescending: false
                case .orderedSame: lhs < rhs
                }
            }
    }

    static func mediaType(of path: String) -> String? {
        guard let dot = path.lastIndex(of: ".") else { return nil }
        return mediaTypes[path[path.index(after: dot)...].lowercased()]
    }

    /// An image's size as shown, from its first bytes. Nil if they don't say, or it isn't an image.
    static func size(of data: Data, isComplete: Bool) -> (width: Int, height: Int)? {
        let source = CGImageSourceCreateIncremental([kCGImageSourceShouldCache: false] as CFDictionary)
        CGImageSourceUpdateData(source, data as CFData, isComplete)
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int,
            width > 0, height > 0
        else { return nil }
        // Orientations 5 to 8 are turned a quarter, which WebKit does too.
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        return orientation >= 5 ? (height, width) : (width, height)
    }
}

/// Makes a comic's cover from the first page of a chapter.
public enum ComicCoverReader {
    /// A JPEG thumbnail of the chapter's first usable page, or nil if it has none. A tall page (a strip meant for
    /// scrolling) is cut to its top, so the cover isn't a sliver. Throws `EPUBMetadataError` if it isn't an archive.
    public static func read(fileAt url: URL, limits: EPUBLimits = .comic) async throws -> Data? {
        try await cover(in: EPUBArchive(fileURL: url, limits: limits), limits: limits)
    }

    /// The same through ranged reads, so the chapter isn't downloaded for its cover. Errors and `fallbackDownload`
    /// are as in `EPUBMetadataReader.read(remote:)`.
    public static func read(
        remote reader: any ByteRangeReading,
        limits: EPUBLimits = .comic,
        fallbackDownload: (URL) async throws -> Void
    ) async throws -> Data? {
        try await RemoteArchive.read(reader, limits: limits, fallbackDownload: fallbackDownload) { archive in
            try await cover(in: archive, limits: limits)
        }
    }

    private static func cover(in archive: EPUBArchive, limits: EPUBLimits) async throws -> Data? {
        // A few pages at most: each one tried is downloaded.
        for path in ComicArchive.pagePaths(in: await archive.filePaths()).prefix(3) {
            guard let data = try? await archive.data(at: path) else { continue }
            let cover = CoverThumbnail.make(
                from: data,
                maxPixelSize: limits.thumbnailMaxPixelSize,
                maxSourcePixels: limits.maxImagePixels,
                cutsTallImages: true
            )
            if let cover { return cover }
        }
        return nil
    }
}
