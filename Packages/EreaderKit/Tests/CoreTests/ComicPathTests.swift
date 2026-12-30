import Core
import Testing

@Suite("Comic folder structure")
struct ComicPathTests {
    @Test(
        "A file's folder is its comic, and its name the chapter",
        arguments: [
            ("/Comics/One Comic/Chapter 01.cbz", "/Comics", "One Comic", "Chapter 01"),
            ("/One Comic/Chapter 01.CBZ", "/", "One Comic", "Chapter 01"),
            ("/One Comic/Chapter 01.cbz", "", "One Comic", "Chapter 01"),
            ("/comics/One Comic/Chapter 01.cbz", "/Comics", "One Comic", "Chapter 01"),
            ("/Comics/One Comic/Volume 1/Chapter 01.cbz", "/Comics", "One Comic", "Volume 1 · Chapter 01"),
            ("/Comics/One Shot.cbz", "/Comics", "One Shot", "One Shot"),
            ("/Elsewhere/One Comic/Chapter 01.cbz", "/Comics", "One Comic", "Chapter 01"),
        ]
    )
    func places(path: String, root: String, comic: String, chapter: String) throws {
        let place = try #require(ComicPath(path: path, root: root))
        #expect(place.comicTitle == comic)
        #expect(place.chapterTitle == chapter)
    }

    @Test("The same folder in another case is the same comic; a loose file is a comic of its own")
    func keys() throws {
        let first = try #require(ComicPath(path: "/A Comic/1.cbz", root: "/"))
        let second = try #require(ComicPath(path: "/a comic/2.cbz", root: "/"))
        let loose = try #require(ComicPath(path: "/A Comic.cbz", root: "/"))
        #expect(first.folderKey == second.folderKey)
        #expect(first.folderKey != loose.folderKey)
        #expect(ComicPath(path: "/", root: "/") == nil)
    }

    @Test("Chapters sort by number, not digit by digit")
    func naturalOrder() {
        #expect(ComicPath.isOrderedBefore("Chapter 2", "Chapter 10"))
        #expect(!ComicPath.isOrderedBefore("Chapter 10", "Chapter 2"))
    }
}
