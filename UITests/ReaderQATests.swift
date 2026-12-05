import XCTest

/// Reader QA (P5.8): the reader with an EPUB 2 book, a fixed-layout book, a right-to-left book, a book of large
/// pictures, and a very long book (`-UITestQABook`, built by the app's `UITestQABook`), and a leak check that
/// opening and closing the reader frees it (`-UITestLeakCheck`).
///
/// Where the reader is comes from the progress slider's value ("42%, Chapter Two"), which follows the page on
/// screen, rather than from the book's text, since Readium may have the next pages loaded already.
final class ReaderQATests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// EPUB 2: the NCX contents, with its nested entry, the chapter names, and a jump.
    @MainActor
    func testEPUB2BookListsItsContentsAndJumps() throws {
        let app = openBook("epub2", firstText: "The First Chapter")
        XCTAssertTrue(location(app).hasSuffix("First"), location(app))
        app.navigationBars.buttons["Contents"].tap()
        for title in ["First", "Second", "Second, Later", "Third"] {
            XCTAssertTrue(app.buttons[title].waitForExistence(timeout: 5), "\(title) isn't listed")
        }
        XCTAssertTrue(app.buttons["First"].isSelected)
        app.buttons["Third"].tap()
        XCTAssertTrue(waitForLocation(app, containing: "Third"), "Contents didn't go to the third chapter")

        // A bookmark there is named after the chapter.
        app.navigationBars.buttons["Add Bookmark"].tap()
        XCTAssertTrue(app.navigationBars.buttons["Remove Bookmark"].waitForExistence(timeout: 5))
        app.navigationBars.buttons["Bookmarks"].tap()
        let row = app.buttons.matching(identifier: "reader-bookmark").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.hasPrefix("Third"), row.label)
    }

    /// Fixed layout: pages turn, the slider and contents move between pages, and the text settings explain why
    /// they're off.
    @MainActor
    func testFixedLayoutBookTurnsAndJumpsByPage() throws {
        let app = openBook("fixed-layout", firstText: "Fixed Page 1")
        XCTAssertTrue(location(app).hasSuffix("Page 1"), location(app))

        app.navigationBars.buttons["Text and Layout"].tap()
        let note = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "fixed layout")).firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 5), "The Font tab doesn't explain the fixed layout")
        app.navigationBars["Text & Layout"].buttons["Done"].tap()

        turnPage(app, towardsLeft: true)
        XCTAssertTrue(waitForLocation(app, containing: "Page 2"), "A swipe didn't turn the page")

        progressSlider(app).adjust(toNormalizedSliderPosition: 0.95)
        XCTAssertTrue(waitForLocation(app, containing: "Page 5"), "The slider didn't go to the last page")

        XCTAssertTrue(jumpInContents(app, to: "Page 3"), "Contents didn't go to the page")
    }

    /// Right to left: a swipe to the right goes forward, one to the left at the start goes nowhere, and the
    /// slider starts at the right.
    @MainActor
    func testRightToLeftBookTurnsAndSlidesFromTheRight() throws {
        let first = "الفصل الأول"
        let second = "الفصل الثاني"
        let third = "الفصل الثالث"
        let app = openBook("rtl", firstText: first)
        XCTAssertTrue(location(app).hasSuffix(first), location(app))
        XCTAssertEqual(percentRead(app), 0)

        // Back from the first page: nothing to go to.
        swipe(app, towardsLeft: true)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        showBars(app)
        XCTAssertEqual(percentRead(app), 0, "A swipe to the left went forward")

        // Forward, page by page, to the second chapter.
        var swipes = 0
        while !location(app).hasSuffix(second), swipes < 12 {
            turnPage(app, towardsLeft: false)
            swipes += 1
        }
        XCTAssertTrue(location(app).hasSuffix(second), "Swiping right didn't reach the second chapter")
        XCTAssertGreaterThan(swipes, 1, "The first chapter should be longer than a page")

        // Back to the start, where the slider's thumb is at the right; dragged to the left, the book moves on to
        // the third chapter.
        app.navigationBars.buttons["Contents"].tap()
        XCTAssertTrue(app.buttons[first].waitForExistence(timeout: 5))
        app.buttons[first].tap()
        XCTAssertTrue(waitForLocation(app, containing: first), "Contents didn't go back to the start")
        XCTAssertEqual(percentRead(app), 0)
        let slider = progressSlider(app)
        let thumb = slider.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
            .withOffset(CGVector(dx: slider.frame.width - 14, dy: 0))
        let left = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
        thumb.press(forDuration: 0.3, thenDragTo: left)
        XCTAssertTrue(waitForLocation(app, containing: third), "Dragging the slider to the left didn't go forward")
    }

    /// Large pictures load, and the slider reaches the last ones.
    @MainActor
    func testPictureBookShowsItsPictures() throws {
        let app = openBook("images", firstText: "Plates 1")
        XCTAssertTrue(app.webViews.images["Plate 1"].waitForExistence(timeout: 30), "The first picture isn't shown")
        XCTAssertTrue(slide(app, to: 0.97, reaching: "Plates 10"), "The slider didn't reach the last chapter")
        XCTAssertTrue(app.webViews.images["Plate 20"].waitForExistence(timeout: 30), "The last picture isn't shown")
    }

    /// 400 chapters and more contents entries than the drawer keeps: it drops the sections, not the end of the
    /// book, opens collapsed around the current chapter, and the slider moves through the whole book.
    @MainActor
    func testLongBookKeepsEveryChapterInItsContents() throws {
        let app = openBook("long", firstText: "Chapter 1")
        app.navigationBars.buttons["Contents"].tap()
        XCTAssertTrue(app.buttons["Chapter 1"].waitForExistence(timeout: 30), "The contents didn't open")
        XCTAssertTrue(app.buttons["Chapter 1"].isSelected, "The current chapter isn't its own entry")
        XCTAssertTrue(app.buttons["Collapse Part 1"].exists, "The current part isn't expanded")
        // Part 2 follows Part 1's ten chapters: at full height its row is loaded.
        expandDrawer(app, titled: "Contents")
        XCTAssertTrue(app.buttons["Expand Part 2"].waitForExistence(timeout: 5), "Other parts aren't collapsed")
        XCTAssertFalse(app.buttons["Section 1"].exists, "The sections should have been dropped")
        app.navigationBars["Contents"].buttons["Done"].tap()

        progressSlider(app).adjust(toNormalizedSliderPosition: 0.5)
        // XCUITest's slider adjustment isn't exact (it landed at 53% once), so anywhere near the middle.
        let halfWay = waitUntil(timeout: 15) { (160...240).contains(chapterNumber(location(app)) ?? 0) }
        XCTAssertTrue(halfWay, "The slider didn't go half way: \(location(app))")

        // The end of the book is listed, highlighted, and scrolled to.
        XCTAssertTrue(slide(app, to: 1, reaching: "Chapter 400"), "The slider didn't reach the end")
        app.navigationBars.buttons["Contents"].tap()
        let last = app.buttons["Chapter 400"]
        XCTAssertTrue(last.waitForExistence(timeout: 30), "The last chapter isn't listed")
        XCTAssertTrue(last.isSelected, "The last chapter isn't highlighted")
        XCTAssertTrue(last.isHittable, "The contents didn't scroll to the current chapter")
    }

    /// Opening and closing the picture book three times leaves no reader, navigator, or publication alive.
    @MainActor
    func testClosingTheReaderFreesIt() throws {
        let app = launch("images", arguments: ["-UITestLeakCheck"])
        for _ in 0..<3 {
            openSeedBook(app, firstText: "Plates 1")
            app.navigationBars.buttons["Contents"].tap()
            XCTAssertTrue(app.navigationBars["Contents"].buttons["Done"].waitForExistence(timeout: 5))
            app.navigationBars["Contents"].buttons["Done"].tap()
            showBars(app)
            app.navigationBars.buttons["Library"].tap()
            XCTAssertTrue(app.tabBars.buttons["Library"].waitForExistence(timeout: 5))
        }
        let counts = app.staticTexts["reader-lifetimes"]
        XCTAssertTrue(counts.waitForExistence(timeout: 5))
        // Three models and publications; at least three navigators (the reader makes one again if the first
        // page doesn't show in time).
        let freed = "Alive: 0 models, 0 navigators, 0 publications. Made: 3, "
        let allFreed = waitUntil(timeout: 15) { counts.label.hasPrefix(freed) && counts.label.hasSuffix(", 3.") }
        XCTAssertTrue(allFreed, "Something is still alive: \(counts.label)")
    }

    // MARK: Helpers

    @MainActor
    private func launch(_ book: String, arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestMode", "-UITestSeedBooks", "-UITestQABook", book] + arguments
        app.launch()
        let library = app.tabBars.buttons["Library"]
        XCTAssertTrue(library.waitForExistence(timeout: 20))
        library.tap()
        waitForSeedBooks(app)
        return app
    }

    /// Opens the seed book (whose file is the QA book) and waits for its first text and the bars.
    @MainActor
    private func openSeedBook(_ app: XCUIApplication, firstText: String) {
        let book = app.descendants(matching: .any).matching(identifier: "library-book")
            .matching(NSPredicate(format: "label BEGINSWITH %@", "The Tombs of Atuan")).firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 15))
        book.tap()
        // Up to 45 s: on CI the first page sometimes never shows, and the reader makes its navigator again after
        // 15 s (`ReaderModel.firstPageTimedOut`).
        let text = app.webViews.staticTexts.matching(NSPredicate(format: "label == %@", firstText)).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 45), "The book didn't open")
        // Then the first location report, which tells the reader which page is on screen: until then the bar shows
        // the library's 42%. Every QA book opens at its start.
        let reported = waitUntil(timeout: 30) { location(app).hasPrefix("0%") }
        XCTAssertTrue(reported, "The reader didn't report the first page: \(location(app))")
    }

    @MainActor
    private func openBook(_ book: String, firstText: String) -> XCUIApplication {
        let app = launch(book)
        openSeedBook(app, firstText: firstText)
        return app
    }

    /// The progress slider, with the bars showing and the slider ready to move. Once shown, the bars stay up until a
    /// tap or a swipe that turns the page (`ReaderModel.pageTurned`); Readium reporting the page again doesn't hide
    /// them.
    @MainActor
    private func progressSlider(_ app: XCUIApplication) -> XCUIElement {
        showBars(app)
        let slider = app.sliders["reader-progress-slider"]
        XCTAssertTrue(slider.waitForExistence(timeout: 5), "The progress slider isn't showing")
        XCTAssertTrue(waitUntil(timeout: 10) { slider.isEnabled }, "The progress slider can't move through the book")
        return slider
    }

    /// The progress slider's value, "42%, Chapter Two", with the bars shown first. Without the direction isolates
    /// (U+2066–U+2069) that the formatted value puts around a right-to-left title.
    @MainActor
    private func location(_ app: XCUIApplication) -> String {
        showBars(app)
        let slider = app.sliders["reader-progress-slider"]
        guard slider.waitForExistence(timeout: 5) else { return "" }
        let value = slider.value as? String ?? ""
        return String(value.unicodeScalars.filter { !(0x2066...0x2069).contains($0.value) }.map(Character.init))
    }

    /// Drags a drawer to its full height, so rows further down are loaded.
    @MainActor
    private func expandDrawer(_ app: XCUIApplication, titled title: String) {
        let bar = app.navigationBars[title]
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05))
        bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.2, thenDragTo: top)
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
    }

    /// Up to 30 s: on CI a jump to a chapter of large pictures can take that long to be reported.
    @MainActor
    private func waitForLocation(_ app: XCUIApplication, containing text: String) -> Bool {
        waitUntil(timeout: 30) { location(app).contains(text) }
    }

    /// Chooses an entry in the contents until the reader reports it, up to two tries: on CI a fixed-layout book
    /// sometimes doesn't report the jump.
    @MainActor
    private func jumpInContents(_ app: XCUIApplication, to title: String) -> Bool {
        for _ in 0..<2 {
            showBars(app)
            app.navigationBars.buttons["Contents"].tap()
            let entry = app.buttons[title]
            guard entry.waitForExistence(timeout: 10) else { continue }
            entry.tap()
            if waitForLocation(app, containing: title) { return true }
        }
        return false
    }

    /// Moves the progress slider until the reader reports `text`, up to three tries: on CI, XCUITest's slider
    /// adjustment is sometimes lost while the reader is still laying out the pages it's leaving.
    @MainActor
    private func slide(_ app: XCUIApplication, to position: CGFloat, reaching text: String) -> Bool {
        for _ in 0..<3 {
            progressSlider(app).adjust(toNormalizedSliderPosition: position)
            if waitForLocation(app, containing: text) { return true }
        }
        return false
    }

    /// The whole percentage read, from the bottom bar.
    @MainActor
    private func percentRead(_ app: XCUIApplication) -> Int? {
        showBars(app)
        let label = app.staticTexts["reader-progress"].label
        return Int(label.prefix { $0.isNumber })
    }

    private func chapterNumber(_ location: String) -> Int? {
        guard let range = location.range(of: "Chapter ") else { return nil }
        return Int(location[range.upperBound...].prefix { $0.isNumber })
    }

    /// A quick swipe across the middle of the screen. (Not on a web view: a fixed-layout book has one per page,
    /// and the first may be off screen.)
    @MainActor
    private func swipe(_ app: XCUIApplication, towardsLeft: Bool) {
        let right = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        let left = app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5))
        let (start, end) = towardsLeft ? (right, left) : (left, right)
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
    }

    /// Turns the page with a swipe, from the bars showing, and waits for the turn to be reported: a page turn hides
    /// the bars. (Without the wait, the bars could hide after the next step had found them showing.)
    @MainActor
    private func turnPage(_ app: XCUIApplication, towardsLeft: Bool) {
        showBars(app)
        swipe(app, towardsLeft: towardsLeft)
        let turned = waitUntil(timeout: 10) { !app.navigationBars.buttons["Library"].exists }
        XCTAssertTrue(turned, "The swipe didn't turn the page")
    }

    /// Shows the bars with a tap in the middle of the page, if they're hidden.
    @MainActor
    private func showBars(_ app: XCUIApplication) {
        let back = app.navigationBars.buttons["Library"]
        guard !back.exists else { return }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(back.waitForExistence(timeout: 5), "A tap didn't show the bars")
    }

    @MainActor
    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        return condition()
    }
}
