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
        let size = textSize(app)
        XCTAssertTrue(size.waitForExistence(timeout: 5))
        XCTAssertTrue(size.label.contains("Book's Own"), size.label)
        app.buttons["reader-text-size-Increment"].tap()
        XCTAssertTrue(waitForLabel(size, containing: "110"), "The text size didn't step up")
        try auditAccessibility(app, excluding: .dynamicType)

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
        try auditAccessibility(app, excluding: .dynamicType)
        app.navigationBars["Text & Layout"].buttons["Done"].tap()

        // Kept when the book is opened again.
        let back = app.navigationBars.buttons["Library"]
        if !back.exists { app.webViews.firstMatch.tap() }
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        openDrawer(app, from: tombs)
        XCTAssertTrue(waitForLabel(textSize(app), containing: "110"), "The text size wasn't kept")
        app.segmentedControls.buttons["Layout"].tap()
        XCTAssertTrue(app.buttons["Sepia"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Sepia"].isSelected, "The page colour wasn't kept")
        XCTAssertEqual(app.switches["Continuous Scrolling"].value as? String, "1", "Scrolling wasn't kept")
    }

    /// The audit can't measure the drawer's lower rows at large sizes: it grows the text until they're pushed out of
    /// the sheet and unloaded. So the drawer is opened at an accessibility size instead (where it opens at full
    /// height), and every row on both tabs must be far taller than its 44 pt at the default size.
    @MainActor
    func testDrawerRowsGrowWithDynamicType() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-UITestMode", "-UITestSeedBooks",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ]
        app.launch()
        let library = app.tabBars.buttons["Library"]
        XCTAssertTrue(library.waitForExistence(timeout: 15))
        library.tap()
        let tombs = app.descendants(matching: .any).matching(identifier: "library-book")
            .matching(NSPredicate(format: "label BEGINSWITH %@", "The Tombs of Atuan")).firstMatch
        openDrawer(app, from: tombs, expand: false)

        let form = app.collectionViews.firstMatch
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        // By identifier: the form unloads rows scrolled away, so positions shift.
        for id in ["text-size", "line-height", "letter-spacing", "word-spacing", "paragraph-spacing"] {
            assertGrown(app.descendants(matching: .any)["reader-\(id)"], in: form, id)
        }
        assertGrown(app.buttons["Use the Book's Font Settings"], in: form, "Reset")
        // Back to the top for the tab control, then the Layout rows.
        for _ in 0..<8 where !app.segmentedControls.firstMatch.isHittable { form.swipeDown() }
        app.segmentedControls.buttons["Layout"].tap()
        for label in ["Sepia", "Justified", "Landscape"] {
            assertGrown(app.buttons[label], in: form, label)
        }
        assertGrown(app.switches["Continuous Scrolling"], in: form, "Continuous Scrolling")
        assertGrown(app.switches["Hyphenation"], in: form, "Hyphenation")
    }

    @MainActor
    private func assertGrown(
        _ row: XCUIElement,
        in form: XCUIElement,
        _ name: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let window = XCUIApplication().windows.firstMatch.frame
        var swipes = 0
        while !(row.exists && window.contains(row.frame)), swipes < 10 {
            form.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(row.exists && window.contains(row.frame), "\(name) isn't on screen", file: file, line: line)
        XCTAssertGreaterThan(row.frame.height, 60, "\(name) didn't grow: \(row.frame)", file: file, line: line)
    }

    /// Opens the book, then the drawer, dragged to its full height so every row is on screen.
    @MainActor
    private func openDrawer(_ app: XCUIApplication, from book: XCUIElement, expand: Bool = true) {
        XCTAssertTrue(book.waitForExistence(timeout: 10))
        book.tap()
        XCTAssertTrue(app.webViews.staticTexts["Chapter One"].waitForExistence(timeout: 20), "The book didn't open")
        let aa = app.navigationBars.buttons["Text and Layout"]
        if !aa.exists { app.webViews.firstMatch.tap() }
        XCTAssertTrue(aa.waitForExistence(timeout: 5))
        aa.tap()
        let title = app.navigationBars["Text & Layout"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), "The drawer didn't open")
        guard expand else { return }
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05))
        title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.2, thenDragTo: top)
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
    }

    @MainActor
    private func textSize(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["reader-text-size"]
    }

    /// Waits up to five seconds for the element's label to contain the text.
    @MainActor
    private func waitForLabel(_ element: XCUIElement, containing text: String) -> Bool {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if element.exists, element.label.contains(text) { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return false
    }
}
