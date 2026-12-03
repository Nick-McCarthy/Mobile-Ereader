import XCTest

/// Settings › Appearance: the app's colours outside the reader. Each appearance is chosen in turn, and the Appearance
/// screen and the library are audited in it (the audit checks contrast). Screenshots of each are kept in the
/// results. See docs/UI_SPEC.md#appearance.
final class AppearanceTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testEachAppearanceIsReadable() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestMode", "-UITestSeedBooks"]
        app.launch()
        let settingsTab = app.tabBars.buttons["Settings"]
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 15))
        settingsTab.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
        let row = app.collectionViews.buttons["Appearance"].firstMatch
        var swipes = 0
        while !(row.exists && row.isHittable), swipes < 5 {
            app.swipeUp()
            swipes += 1
        }
        row.tap()
        XCTAssertTrue(app.navigationBars["Appearance"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["System"].isSelected, "System isn't the starting appearance")

        for option in ["Sepia", "Custom", "Dark", "White"] {
            let button = app.buttons[option]
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            button.tap()
            XCTAssertTrue(button.isSelected, "\(option) wasn't chosen")
            if option == "Custom" {
                let note = app.descendants(matching: .any).matching(identifier: "reader-contrast").firstMatch
                XCTAssertTrue(note.waitForExistence(timeout: 5), "The contrast note isn't shown")
            }
            keepScreenshot(app, "Appearance, \(option)")
            try auditAccessibility(app)

            app.tabBars.buttons["Library"].tap()
            waitForSeedBooks(app)
            keepScreenshot(app, "Library, \(option)")
            try auditAccessibility(app)

            settingsTab.tap()
            XCTAssertTrue(app.navigationBars["Appearance"].waitForExistence(timeout: 10))
        }
    }

    @MainActor
    private func keepScreenshot(_ app: XCUIApplication, _ name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
