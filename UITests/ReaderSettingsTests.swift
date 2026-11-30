import XCTest

/// The reader's "Aa" drawer (P5.3–P5.4): its Font and Layout tabs change the book, pass the accessibility audit,
/// and are kept for the next book opened.
final class ReaderSettingsTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testAaDrawerChangesAndKeepsSettings() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestMode", "-UITestSeedBooks"]
        app.launch()
        let library = app.tabBars.buttons["Library"]
        XCTAssertTrue(library.waitForExistence(timeout: 15))
        library.tap()
        let tombs = app.descendants(matching: .any).matching(identifier: "library-book")
            .matching(NSPredicate(format: "label BEGINSWITH %@", "The Tombs of Atuan, ")).firstMatch
        XCTAssertTrue(tombs.waitForExistence(timeout: 15))

        openDrawer(app, from: tombs)
        // Font tab: the size starts as the book's own and steps up by 10%.
        let size = app.steppers.firstMatch
        XCTAssertTrue(size.waitForExistence(timeout: 5))
        XCTAssertTrue(text(app, containing: "Book's Own").exists)
        size.buttons["Increment"].tap()
        XCTAssertTrue(text(app, containing: "110").waitForExistence(timeout: 5), "The text size didn't step up")
        try auditAccessibility(app)

        // Layout tab: page colour and continuous scrolling.
        app.segmentedControls.buttons["Layout"].tap()
        let sepia = app.buttons["Sepia"]
        XCTAssertTrue(sepia.waitForExistence(timeout: 5))
        sepia.tap()
        XCTAssertTrue(sepia.isSelected, "Sepia wasn't selected")
        let scrolling = app.switches["Continuous Scrolling"]
        XCTAssertTrue(scrolling.exists)
        XCTAssertEqual(scrolling.value as? String, "0")
        scrolling.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertEqual(scrolling.value as? String, "1", "Continuous scrolling didn't turn on")
        try auditAccessibility(app)
        app.navigationBars["Text & Layout"].buttons["Done"].tap()

        // Kept when the book is opened again.
        let back = app.navigationBars.buttons["Library"]
        if !back.exists { app.webViews.firstMatch.tap() }
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        openDrawer(app, from: tombs)
        XCTAssertTrue(text(app, containing: "110").waitForExistence(timeout: 5), "The text size wasn't kept")
        app.segmentedControls.buttons["Layout"].tap()
        XCTAssertTrue(app.buttons["Sepia"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Sepia"].isSelected, "The page colour wasn't kept")
        XCTAssertEqual(app.switches["Continuous Scrolling"].value as? String, "1", "Scrolling wasn't kept")
    }

    /// Opens the book, then the drawer, at its full height so every row is on screen.
    @MainActor
    private func openDrawer(_ app: XCUIApplication, from book: XCUIElement) {
        XCTAssertTrue(book.waitForExistence(timeout: 10))
        book.tap()
        XCTAssertTrue(app.webViews.staticTexts["Chapter One"].waitForExistence(timeout: 20), "The book didn't open")
        let aa = app.navigationBars.buttons["Text and Layout"]
        if !aa.exists { app.webViews.firstMatch.tap() }
        XCTAssertTrue(aa.waitForExistence(timeout: 5))
        aa.tap()
        let title = app.navigationBars["Text & Layout"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), "The drawer didn't open")
        title.swipeUp()
        RunLoop.current.run(until: Date().addingTimeInterval(1))
    }

    @MainActor
    private func text(_ app: XCUIApplication, containing value: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", value)).firstMatch
    }
}
