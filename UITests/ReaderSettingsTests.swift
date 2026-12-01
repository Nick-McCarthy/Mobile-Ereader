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
        waitForSeedBooks(app)
        let tombs = app.descendants(matching: .any).matching(identifier: "library-book")
            .matching(NSPredicate(format: "label BEGINSWITH %@", "The Tombs of Atuan, ")).firstMatch
        XCTAssertTrue(tombs.waitForExistence(timeout: 15))

        openDrawer(app, from: tombs)
        // Font tab: the size starts as the book's own and steps up by 10%.
        let size = textSize(app)
        XCTAssertTrue(size.waitForExistence(timeout: 5))
        XCTAssertEqual(size.label, "Book's Own")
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

    /// *Custom* shows background and text colour pickers and their contrast, and is kept (P5.4a).
    @MainActor
    func testCustomPageColour() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestMode", "-UITestSeedBooks"]
        app.launch()
        let library = app.tabBars.buttons["Library"]
        XCTAssertTrue(library.waitForExistence(timeout: 15))
        library.tap()
        waitForSeedBooks(app)
        let tombs = app.descendants(matching: .any).matching(identifier: "library-book")
            .matching(NSPredicate(format: "label BEGINSWITH %@", "The Tombs of Atuan, ")).firstMatch
        openDrawer(app, from: tombs)
        app.segmentedControls.buttons["Layout"].tap()
        let custom = app.buttons["Custom"]
        XCTAssertTrue(custom.waitForExistence(timeout: 5))
        custom.tap()
        XCTAssertTrue(custom.isSelected, "Custom wasn't selected")
        for name in ["Background", "Text"] {
            let picker = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", name)).firstMatch
            XCTAssertTrue(picker.waitForExistence(timeout: 5), "No \(name) colour picker")
        }
        // The starting colours are dark grey on warm paper, about 13:1.
        let contrast = app.descendants(matching: .any)["reader-contrast"]
        XCTAssertTrue(contrast.waitForExistence(timeout: 5))
        XCTAssertTrue(contrast.label.hasPrefix("Contrast 12.9:1"), contrast.label)
        // Without the contrast check: the colour pickers' swatches show the reader's own colours (the cream
        // background is about 1.1:1 on its white row), and the audit reports one of them, unnamed, in about half the
        // runs (P5.8). The texts here use the same styles as the rest of the drawer, whose audits do check contrast.
        try auditAccessibility(app, excluding: [.dynamicType, .contrast])

        app.navigationBars["Text & Layout"].buttons["Done"].tap()
        let aa = app.navigationBars.buttons["Text and Layout"]
        if !aa.exists { app.webViews.firstMatch.tap() }
        XCTAssertTrue(aa.waitForExistence(timeout: 5))
        aa.tap()
        app.segmentedControls.buttons["Layout"].tap()
        XCTAssertTrue(app.buttons["Custom"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Custom"].isSelected, "Custom wasn't kept")
    }

    /// The audit can't measure the drawer's lower rows at large sizes: it grows the text until they're pushed out of
    /// the sheet and unloaded. So the drawer is opened at an accessibility size instead (where it opens at full
    /// height), and every row on both tabs must be far taller than its 44 pt at the default size (each spacing's
    /// value text, twice its 20 pt).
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
        waitForSeedBooks(app)
        let tombs = app.descendants(matching: .any).matching(identifier: "library-book")
            .matching(NSPredicate(format: "label BEGINSWITH %@", "The Tombs of Atuan")).firstMatch
        openDrawer(app, from: tombs, expand: false)

        let form = app.collectionViews.firstMatch
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        // Each value's text, by identifier (the form unloads rows scrolled away, so positions shift). The stepper
        // control itself keeps its size; the text beside it is about 20 pt tall at the default size.
        for id in ["text-size", "line-height", "letter-spacing", "word-spacing", "paragraph-spacing"] {
            assertGrown(app.staticTexts["reader-\(id)-value"], in: form, id, minimumHeight: 40)
        }
        assertGrown(app.buttons["Use the Book's Font Settings"], in: form, "Reset")
        // Back to the top for the tab control, then the Layout rows.
        for _ in 0..<8 where !app.segmentedControls.firstMatch.isHittable { form.swipeDown() }
        app.segmentedControls.buttons["Layout"].tap()
        // In order down the tab: the check only scrolls down.
        assertGrown(app.buttons["Sepia"], in: form, "Sepia")
        assertGrown(app.switches["Continuous Scrolling"], in: form, "Continuous Scrolling")
        assertGrown(app.buttons["Justified"], in: form, "Justified")
        assertGrown(app.switches["Hyphenation"], in: form, "Hyphenation")
        assertGrown(app.buttons["Landscape"], in: form, "Landscape")
    }

    @MainActor
    private func assertGrown(
        _ row: XCUIElement,
        in form: XCUIElement,
        _ name: String,
        minimumHeight: CGFloat = 60,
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
        XCTAssertGreaterThan(
            row.frame.height, minimumHeight, "\(name) didn't grow: \(row.frame)", file: file, line: line)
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
    /// The text size's value, as shown beside its stepper.
    private func textSize(_ app: XCUIApplication) -> XCUIElement {
        app.staticTexts["reader-text-size-value"]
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
