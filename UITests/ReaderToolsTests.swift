import XCTest

/// The reader's bookmarks (P5.5), contents (P5.6), and progress slider (P5.7), on the two-chapter test book, whose
/// table of contents lists "One" and "Two".
///
/// The drawers' audits leave out the Dynamic Type check, as the "Aa" drawer's do (it grows the text until rows leave
/// the sheet); `testDrawerRowsGrowWithDynamicType` opens both at an accessibility size instead.
final class ReaderToolsTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testBookmarksAddJumpAndDelete() throws {
        let app = openBook()
        let bar = app.navigationBars
        let add = bar.buttons["Add Bookmark"]
        let remove = bar.buttons["Remove Bookmark"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        XCTAssertTrue(remove.waitForExistence(timeout: 5), "The page wasn't bookmarked")

        // The second chapter's pages aren't bookmarked.
        turnToSecondChapter(app)
        showBars(app)
        XCTAssertTrue(add.waitForExistence(timeout: 5), "A page in the second chapter shows as bookmarked")

        // The list shows the bookmark's chapter; tapping it goes back to its page.
        bar.buttons["Bookmarks"].tap()
        let row = app.buttons.matching(identifier: "reader-bookmark").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "The bookmark isn't listed")
        XCTAssertTrue(row.label.hasPrefix("One"), row.label)
        expandDrawer(app, titled: "Bookmarks")
        try auditAccessibility(app, excluding: .dynamicType)
        row.tap()
        XCTAssertTrue(waitUntil { !bar.buttons["Library"].exists }, "Going to the bookmark didn't turn the page")
        showBars(app)
        XCTAssertTrue(remove.waitForExistence(timeout: 5), "The bookmark didn't go back to its page")

        // Swipe to delete.
        bar.buttons["Bookmarks"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.swipeLeft()
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.staticTexts["No Bookmarks"].waitForExistence(timeout: 5), "The bookmark wasn't deleted")
        expandDrawer(app, titled: "Bookmarks")
        try auditAccessibility(app, excluding: .dynamicType)
        app.navigationBars["Bookmarks"].buttons["Done"].tap()
        XCTAssertTrue(add.waitForExistence(timeout: 5), "The page still shows as bookmarked")
    }

    @MainActor
    func testContentsShowsChapterAndJumps() throws {
        let app = openBook()
        app.navigationBars.buttons["Contents"].tap()
        let one = app.buttons["One"]
        let two = app.buttons["Two"]
        XCTAssertTrue(one.waitForExistence(timeout: 5), "The contents aren't listed")
        XCTAssertTrue(one.isSelected, "The current chapter isn't highlighted")
        XCTAssertFalse(two.isSelected)
        expandDrawer(app, titled: "Contents")
        try auditAccessibility(app, excluding: .dynamicType)

        two.tap()
        XCTAssertTrue(
            app.webViews.staticTexts["Chapter Two"].waitForExistence(timeout: 10), "Contents didn't go to the chapter")
        XCTAssertTrue(waitUntil { !app.navigationBars.buttons["Library"].exists })
        showBars(app)
        app.navigationBars.buttons["Contents"].tap()
        XCTAssertTrue(two.waitForExistence(timeout: 5))
        XCTAssertTrue(two.isSelected, "The new chapter isn't highlighted")
    }

    @MainActor
    func testProgressSliderJumpsAndKeepsBars() throws {
        let app = openBook()
        let slider = app.sliders["reader-progress-slider"]
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["One"].exists, "The bottom bar doesn't show the chapter")
        slider.adjust(toNormalizedSliderPosition: 0.95)
        // The bottom bar names the chapter the book moved to.
        XCTAssertTrue(app.staticTexts["Two"].waitForExistence(timeout: 10), "The slider didn't move through the book")
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        XCTAssertTrue(app.navigationBars.buttons["Library"].exists, "The bars hid after a slider jump")
        let percent = app.staticTexts["reader-progress"].label
        // At least the second chapter's start (half way through this book's positions).
        let value = Int(percent.prefix { $0.isNumber }) ?? 0
        XCTAssertGreaterThanOrEqual(value, 50, percent)
        try auditAccessibility(app)
    }

    /// The drawers can't be fully audited at large sizes (see the class comment), so they're opened at an
    /// accessibility size and their rows must be far taller than at the default size.
    @MainActor
    func testDrawerRowsGrowWithDynamicType() throws {
        let app = openBook(arguments: [
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ])
        let bar = app.navigationBars
        XCTAssertTrue(bar.buttons["Add Bookmark"].waitForExistence(timeout: 5))
        bar.buttons["Add Bookmark"].tap()
        XCTAssertTrue(bar.buttons["Remove Bookmark"].waitForExistence(timeout: 5))

        bar.buttons["Bookmarks"].tap()
        let row = app.buttons.matching(identifier: "reader-bookmark").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        // Three lines of text: about 80 pt at the default size.
        XCTAssertGreaterThan(row.frame.height, 160, "The bookmark row didn't grow: \(row.frame)")
        app.navigationBars["Bookmarks"].buttons["Done"].tap()

        XCTAssertTrue(bar.buttons["Contents"].waitForExistence(timeout: 5))
        bar.buttons["Contents"].tap()
        let one = app.buttons["One"]
        XCTAssertTrue(one.waitForExistence(timeout: 5))
        // One line: about 22 pt at the default size.
        XCTAssertGreaterThan(one.frame.height, 50, "The contents row didn't grow: \(one.frame)")
    }

    // MARK: Helpers

    /// Opens the two-chapter test book, with its bars showing.
    @MainActor
    private func openBook(arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestMode", "-UITestSeedBooks"] + arguments
        app.launch()
        let library = app.tabBars.buttons["Library"]
        XCTAssertTrue(library.waitForExistence(timeout: 15))
        library.tap()
        waitForSeedBooks(app)
        let tombs = app.descendants(matching: .any).matching(identifier: "library-book")
            .matching(NSPredicate(format: "label BEGINSWITH %@", "The Tombs of Atuan")).firstMatch
        XCTAssertTrue(tombs.waitForExistence(timeout: 15))
        tombs.tap()
        XCTAssertTrue(app.webViews.staticTexts["Chapter One"].waitForExistence(timeout: 20), "The book didn't open")
        XCTAssertTrue(app.navigationBars.buttons["Library"].waitForExistence(timeout: 5))
        // The first location report, which tells the reader which page is on screen.
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        return app
    }

    /// Swipes until the second chapter shows (the swipes hide the bars).
    @MainActor
    private func turnToSecondChapter(_ app: XCUIApplication) {
        let content = app.webViews.firstMatch
        let second = app.webViews.staticTexts["Chapter Two"]
        var swipes = 0
        while !second.exists, swipes < 8 {
            content.swipeLeft()
            swipes += 1
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        }
        XCTAssertTrue(second.exists, "Swiping didn't reach the second chapter")
    }

    /// Drags a drawer to its full height, so the audit (which grows the text) measures rows that fit, as the "Aa"
    /// drawer's tests do.
    @MainActor
    private func expandDrawer(_ app: XCUIApplication, titled title: String) {
        let bar = app.navigationBars[title]
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05))
        bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.2, thenDragTo: top)
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
    }

    /// Shows the bars with a tap on the page, if they're hidden.
    @MainActor
    private func showBars(_ app: XCUIApplication) {
        let back = app.navigationBars.buttons["Library"]
        if !back.exists { app.webViews.firstMatch.tap() }
        XCTAssertTrue(back.waitForExistence(timeout: 5), "A tap didn't show the bars")
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return condition()
    }
}
