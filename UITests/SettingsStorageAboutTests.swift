import XCTest

/// Settings › Storage and About & Privacy (P4.4): sizes, licences, *Delete All App Data*, and accessibility audits
/// in light and Dark Mode.
final class SettingsStorageAboutTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// The seeded library has one imported book with a stand-in file and no downloaded remote books, so *Remove All
    /// Downloads* is hidden. Removing downloads is covered by `LibraryStorageTests`.
    @MainActor
    func testStorageShowsSizesAndPassesAudit() throws {
        let app = launchInSettings()
        tapFormButton(app, "Storage")
        XCTAssertTrue(app.navigationBars["Storage"].waitForExistence(timeout: 10))
        let imported = element(app, beginningWith: "Imported Books")
        XCTAssertTrue(imported.waitForExistence(timeout: 10))
        XCTAssertTrue(imported.label.contains("1 book"), imported.label)
        XCTAssertTrue(element(app, beginningWith: "Downloads,").label.contains("0 books"))
        XCTAssertFalse(app.buttons["Remove All Downloads…"].exists, "Nothing is downloaded, so nothing to remove")
        try auditAccessibility(app)
    }

    @MainActor
    func testAboutShowsLicencesAndPassesAudit() throws {
        let app = launchInSettings()
        tapFormButton(app, "About & Privacy")
        XCTAssertTrue(app.navigationBars["About & Privacy"].waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, beginningWith: "Version").exists)
        try auditAccessibility(app)

        tapFormButton(app, "Open-Source Licences")
        XCTAssertTrue(app.navigationBars["Licences"].waitForExistence(timeout: 10))
        try auditAccessibility(app)
        tapFormButton(app, "GRDB")
        let text = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Gwendal Rou")).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 10), "GRDB's licence text isn't bundled")
    }

    @MainActor
    func testDeleteAllAppDataEmptiesTheApp() throws {
        let app = launchInSettings()
        tapFormButton(app, "About & Privacy")
        tapFormButton(app, "Delete All App Data…")
        let confirm = app.sheets.buttons["Delete All Data"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 15), "Didn't return to Settings")

        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(app.staticTexts["No Books Yet"].waitForExistence(timeout: 10), "The library wasn't emptied")
        app.tabBars.buttons["Collections"].tap()
        XCTAssertTrue(app.staticTexts["No Collections"].waitForExistence(timeout: 10), "Collections weren't deleted")
    }

    @MainActor
    func testDarkModeStorageAndAboutPassAudit() throws {
        XCUIDevice.shared.appearance = .dark
        addTeardownBlock { @MainActor in XCUIDevice.shared.appearance = .light }
        // Lets the switch finish before the app launches, so the first screen isn't audited mid-change.
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let app = launchInSettings()
        tapFormButton(app, "Storage")
        XCTAssertTrue(element(app, beginningWith: "Imported Books").waitForExistence(timeout: 10))
        try auditAccessibility(app)
        app.navigationBars["Storage"].buttons.firstMatch.tap()
        tapFormButton(app, "About & Privacy")
        XCTAssertTrue(app.navigationBars["About & Privacy"].waitForExistence(timeout: 10))
        try auditAccessibility(app)
    }

    /// The rows the audit can't measure (they're pushed below the window as it grows the text,
    /// `XCTestCase.rowsCheckedAtLargeType`) do grow with Dynamic Type: at an accessibility size each is far taller
    /// than its 44-52 pt at the default size (A2.4).
    @MainActor
    func testLowestRowsGrowWithDynamicType() throws {
        let app = launchInSettings(textSize: "UICTContentSizeCategoryAccessibilityXXXL")
        for label in ["Comic Sources", "Appearance", "Storage", "About & Privacy"] {
            assertGrown(app, label)
        }
        tapFormButton(app, "About & Privacy")
        XCTAssertTrue(app.navigationBars["About & Privacy"].waitForExistence(timeout: 10))
        assertGrown(app, "Privacy Policy")
        assertGrown(app, "Delete All App Data…")

        // The custom colours' contrast note, under the Appearance choices: about 30 pt at the default size.
        app.navigationBars["About & Privacy"].buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
        tapFormButton(app, "Appearance")
        XCTAssertTrue(app.navigationBars["Appearance"].waitForExistence(timeout: 10))
        tapFormButton(app, "Custom")
        let note = app.collectionViews.firstMatch.descendants(matching: .any)
            .matching(identifier: "reader-contrast").firstMatch
        assertGrown(app, note, named: "The contrast note", above: 45)

        let checked: Set = [
            "Comic Sources", "Appearance", "Storage", "About & Privacy", "Privacy Policy", "Delete All App Data…",
            "reader-contrast",
        ]
        XCTAssertEqual(checked, XCTestCase.rowsCheckedAtLargeType, "Check every row the audit skips")
    }

    @MainActor
    private func assertGrown(
        _ app: XCUIApplication,
        _ label: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let button = app.collectionViews.firstMatch.buttons[label].firstMatch
        assertGrown(app, button, named: label, above: 70, file: file, line: line)
    }

    /// Scrolls the form until the element is on screen, then checks it's taller than `height`.
    @MainActor
    private func assertGrown(
        _ app: XCUIApplication,
        _ element: XCUIElement,
        named name: String,
        above height: CGFloat,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        // At this size the row starts below the window, and the form loads it only once it's scrolled to.
        let form = app.collectionViews.firstMatch
        XCTAssertTrue(form.waitForExistence(timeout: 10), "No form", file: file, line: line)
        var swipes = 0
        while !(element.exists && element.isHittable), swipes < 8 {
            form.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(element.isHittable, "No \(name) on screen", file: file, line: line)
        XCTAssertGreaterThan(
            element.frame.height, height, "\(name) didn't grow with Dynamic Type: \(element.frame)",
            file: file, line: line)
    }

    @MainActor
    private func launchInSettings(textSize: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestMode", "-UITestSeedBooks"]
        if let textSize { app.launchArguments += ["-UIPreferredContentSizeCategoryName", textSize] }
        app.launch()
        let tab = app.tabBars.buttons["Settings"]
        XCTAssertTrue(tab.waitForExistence(timeout: 15))
        tab.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
        return app
    }

    /// Scrolls the form or list until the button is on screen, then taps it. Looks only in the form, because the
    /// tab bar has a "Library" button too.
    @MainActor
    private func tapFormButton(_ app: XCUIApplication, _ label: String) {
        let button = app.collectionViews.buttons[label].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), "No \(label) button")
        var swipes = 0
        while !button.isHittable, swipes < 5 {
            app.collectionViews.firstMatch.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(button.isHittable, "\(label) isn't on screen")
        button.tap()
    }

    @MainActor
    private func element(_ app: XCUIApplication, beginningWith label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
    }
}
