/// What a linked folder holds. Books and comics are linked, synced, and unlinked separately, even in the same service.
/// See docs/COMICS.md.
public enum LibraryContent: String, CaseIterable, Codable, Sendable {
    /// EPUB files, for the Library tab.
    case books
    /// A folder per comic holding a CBZ file per chapter, for the Comics tab.
    case comics

    /// The extension of the files that are listed; everything else in the folder is ignored.
    public var fileExtension: String {
        switch self {
        case .books: "epub"
        case .comics: "cbz"
        }
    }

    public func matches(fileName: String) -> Bool {
        fileName.lowercased().hasSuffix(".\(fileExtension)")
    }
}
