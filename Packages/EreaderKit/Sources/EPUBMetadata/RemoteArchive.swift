import Core
import Foundation

/// Parses a remote ZIP (an EPUB or a CBZ) through ranged reads, or from a temporary full copy when those don't work.
enum RemoteArchive {
    /// If the server ignores ranges, or the archive can't be read remotely, `fallbackDownload` is asked to write the
    /// whole file to the temporary URL it is given; that copy is parsed and then deleted. Errors from `reader` (other
    /// than `ByteRangeError`) are rethrown as they are and don't trigger the fallback.
    static func read<Value>(
        _ reader: any ByteRangeReading,
        limits: EPUBLimits,
        fallbackDownload: (URL) async throws -> Void,
        parse: (EPUBArchive) async throws -> Value
    ) async throws -> Value {
        let source = RemoteZipReader(reader: reader)
        do {
            let archive = try await EPUBArchive(remote: source, limits: limits)
            let value = try await parse(archive)
            // A failed read can also hide inside a skipped cover, so success counts only if none failed.
            if await source.cache.readerError == nil { return value }
        } catch EPUBMetadataError.unreadableArchive {
            // Unreadable remotely: a reader error is rethrown below, otherwise the full file is tried.
        } catch is ByteRangeError {
            // Ranged reads don't work for this file: fall back below.
        }
        if let readerError = await source.cache.readerError, !(readerError is ByteRangeError) {
            throw readerError
        }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "metadata-\(UUID().uuidString)",
            isDirectory: true
        )
        // The copy inherits the directory's protection class.
        try FileProtection.createDirectory(at: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("copy.zip")
        try await fallbackDownload(file)
        return try await parse(EPUBArchive(fileURL: file, limits: limits))
    }
}
