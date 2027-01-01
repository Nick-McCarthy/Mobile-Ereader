import Foundation

/// Which comic and chapter a listed CBZ file is, from where it sits under the linked comics folder: a folder per
/// comic, holding a CBZ file per chapter. See docs/COMICS.md#folder-structure.
///
/// - `One Comic/Chapter 01.cbz`: the chapter "Chapter 01" of "One Comic".
/// - `One Comic/Volume 1/Chapter 01.cbz`: "Volume 1 · Chapter 01" of "One Comic".
/// - `One Shot.cbz`, loose in the linked folder: a comic of its own, "One Shot", with one chapter.
public struct ComicPath: Equatable, Sendable {
    /// Identifies the comic within its source: the folder's name, ignoring case.
    public let folderKey: String
    public let comicTitle: String
    public let chapterTitle: String

    /// Nil if `path` has no file name. Both paths are display paths, such as "/Comics/One Comic/Chapter 01.cbz" under
    /// "/Comics"; a root of "/" or "" is the whole drive.
    public init?(path: String, root: String) {
        let components = Self.components(of: path)
        let rootComponents = Self.components(of: root)
        guard let file = components.last else { return nil }

        let isUnderRoot =
            components.count > rootComponents.count
            && zip(components, rootComponents).allSatisfy { Self.key($0) == Self.key($1) }
        // A path that isn't under the root as written (a provider naming the folder another way) still has the
        // folder the file is in.
        let relative = isUnderRoot ? Array(components.dropFirst(rootComponents.count)) : Array(components.suffix(2))

        let name = Self.withoutExtension(file)
        guard relative.count > 1, let folder = relative.first else {
            folderKey = Self.key(file)
            comicTitle = name
            chapterTitle = name
            return
        }
        folderKey = Self.key(folder)
        comicTitle = folder
        chapterTitle = (relative.dropFirst().dropLast() + [name]).joined(separator: " · ")
    }

    private static func components(of path: String) -> [String] {
        path.split(separator: "/").map(String.init)
    }

    private static func key(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping.lowercased()
    }

    private static func withoutExtension(_ name: String) -> String {
        let fileExtension = ".\(LibraryContent.comics.fileExtension)"
        guard name.lowercased().hasSuffix(fileExtension), name.count > fileExtension.count else { return name }
        return String(name.dropLast(fileExtension.count))
    }

    /// Natural order, as the Files app sorts names: "Chapter 2" before "Chapter 10".
    public static func isOrderedBefore(_ lhs: String, _ rhs: String) -> Bool {
        lhs.localizedStandardCompare(rhs) == .orderedAscending
    }
}
