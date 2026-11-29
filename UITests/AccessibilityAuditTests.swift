import XCTest

/// Runs Xcode's accessibility audit (labels, contrast, hit areas, Dynamic Type, …) on the Library: empty, and
/// with books in each download state in the grid and the list (findings F-F1, P3.1), plus the empty Collections
/// and Settings tabs, in light and Dark Mode (P3.7). A failure names the element and the issue.
final class AccessibilityAuditTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testEmptyLibraryPassesAudit() throws {
        let app = launch(arguments: ["-UITestMode"])
        try auditEmptyApp(app)
    }

    /// The same screens in Dark Mode, where contrast is checked against the dark backgrounds.
    @MainActor
    func testDarkModeEmptyLibraryPassesAudit() throws {
        useDarkMode()
        let app = launch(arguments: ["-UITestMode"])
        try auditEmptyApp(app)
    }

    @MainActor
    func testDarkModeLibraryPassesAudit() throws {
        useDarkMode()
        let app = launch(arguments: ["-UITestMode", "-UITestSeedBooks"])
        XCTAssertTrue(book(app, "The Tombs of Atuan").waitForExistence(timeout: 15))
        attachScreenshot(app, named: "Library grid, dark")
        try auditAccessibility(app)

        app.navigationBars["Library"].buttons["View"].tap()
        let list = app.buttons["List"]
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        list.tap()
        XCTAssertTrue(app.cells.firstMatch.waitForExistence(timeout: 10), "The list didn't appear")
        attachScreenshot(app, named: "Library list, dark")
        try auditAccessibility(app)
    }

    @MainActor
    func testLibraryGridPassesAudit() throws {
        let app = launch(arguments: ["-UITestMode", "-UITestSeedBooks"])
        // Each cell is one element: "Title, Author", with the download state and progress as its value.
        let tombs = book(app, "The Tombs of Atuan")
        XCTAssertTrue(tombs.waitForExistence(timeout: 15))
        XCTAssertEqual(tombs.value as? String, "Downloaded, 42% read, Published 1971")
        XCTAssertEqual(book(app, "Unknown Title").value as? String, "Not downloaded, Not linked")
        XCTAssertEqual(book(app, "The Left Hand of Darkness").value as? String, "Download failed, Not linked")
        XCTAssertEqual(book(app, "Anathem").value as? String, "Missing from source, Not linked")
        attachScreenshot(app, named: "Library grid")
        try auditAccessibility(app)
    }

    @MainActor
    func testLibraryListPassesAudit() throws {
        let app = launch(arguments: ["-UITestMode", "-UITestSeedBooks"])
        XCTAssertTrue(book(app, "The Tombs of Atuan").waitForExistence(timeout: 15))
        app.navigationBars["Library"].buttons["View"].tap()
        let list = app.buttons["List"]
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        list.tap()

        XCTAssertTrue(app.cells.firstMatch.waitForExistence(timeout: 10), "The list didn't appear")
        let tombs = book(app, "The Tombs of Atuan")
        XCTAssertTrue(tombs.waitForExistence(timeout: 10))
        XCTAssertEqual(tombs.value as? String, "Downloaded, 42% read, Published 1971")
        attachScreenshot(app, named: "Library list")
        try auditAccessibility(app)
    }

    /// The empty library with its buttons, then the Collections and Settings tabs.
    @MainActor
    private func auditEmptyApp(_ app: XCUIApplication) throws {
        XCTAssertTrue(app.staticTexts["No Books Yet"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Connect iCloud Drive"].exists)
        XCTAssertTrue(app.buttons["Import a File"].exists)
        try auditAccessibility(app)

        app.tabBars.buttons["Collections"].tap()
        XCTAssertTrue(app.staticTexts["No Collections"].waitForExistence(timeout: 10))
        // Audited once the tab's transition has finished: mid-fade, its button's contrast is measured too low.
        let newCollection = app.buttons["New Collection"].firstMatch
        XCTAssertTrue(newCollection.waitForExistence(timeout: 5))
        let settled = expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: newCollection)
        wait(for: [settled], timeout: 5)
        try auditAccessibility(app)

        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
        try auditAccessibility(app)
    }

    /// Switches the simulator to Dark Mode for this test, and back to light afterwards.
    @MainActor
    private func useDarkMode() {
        XCUIDevice.shared.appearance = .dark
        // Lets the switch finish before the app launches, so the first screen isn't audited mid-change.
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        addTeardownBlock { @MainActor in XCUIDevice.shared.appearance = .light }
    }

    /// The cell or row of the book with this title.
    @MainActor
    private func book(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "\(title), ")).firstMatch
    }

    @MainActor
    private func attachScreenshot(_ app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func launch(arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        let library = app.tabBars.buttons["Library"]
        XCTAssertTrue(library.waitForExistence(timeout: 15))
        library.tap()
        return app
    }
}
