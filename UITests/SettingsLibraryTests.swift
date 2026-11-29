import XCTest

/// Settings › Library: the author name format (P4.3); *Create Collection…*, *Create Series…*, and the *Manage
/// Collections* / *Manage Series* lists with rename and delete (P4.2); and accessibility audits of the Library
/// screen and the lists in light and Dark Mode.
final class SettingsLibraryTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testCreateRenameAndDeleteCollection() throws {
        let app = launchInSettings()
        try auditAccessibility(app)
        tapSettingsButton(app, "Create Collection…")
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Sci-Fi")
        app.alerts.buttons["Create"].tap()
        XCTAssertTrue(waitForAbsence(app.alerts.firstMatch), "The name prompt didn't close")
        XCTAssertFalse(app.alerts["Couldn't Save"].waitForExistence(timeout: 2), "Creating the collection failed")

        tapSettingsButton(app, "Manage Collections")
        XCTAssertTrue(app.navigationBars["Manage Collections"].waitForExistence(timeout: 10))
        let created = row(app, "Sci-Fi, 0 books")
        XCTAssertTrue(created.waitForExistence(timeout: 10), "The new collection isn't listed")
        // In the user's order: a new collection goes last.
        let order = ["Le Guin, 2 books", "Favourites, 1 book", "Sci-Fi, 0 books"]
        XCTAssertEqual(rows(app).allElementsBoundByIndex.map(\.label), order)
        try auditAccessibility(app)

        // Tapping a row renames it.
        created.tap()
        let renameField = app.alerts.textFields.firstMatch
        XCTAssertTrue(renameField.waitForExistence(timeout: 5))
        XCTAssertEqual(renameField.value as? String, "Sci-Fi")
        renameField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6) + "Science Fiction")
        app.alerts.buttons["Rename"].tap()
        let renamed = row(app, "Science Fiction, 0 books")
        XCTAssertTrue(renamed.waitForExistence(timeout: 10), "The collection wasn't renamed")

        renamed.press(forDuration: 1.5)
        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        let confirm = app.sheets.buttons["Delete Collection"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(waitForAbsence(renamed), "The collection wasn't deleted")
        XCTAssertEqual(rows(app).count, 2)
    }

    @MainActor
    func testCreateSeriesAndManageSeries() throws {
        let app = launchInSettings()
        tapSettingsButton(app, "Create Series…")
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Dune")
        app.alerts.buttons["Create"].tap()
        XCTAssertTrue(waitForAbsence(app.alerts.firstMatch), "The name prompt didn't close")
        XCTAssertFalse(app.alerts["Couldn't Save"].waitForExistence(timeout: 2), "Creating the series failed")

        tapSettingsButton(app, "Manage Series")
        XCTAssertTrue(app.navigationBars["Manage Series"].waitForExistence(timeout: 10))
        XCTAssertTrue(row(app, "Dune, 0 books").waitForExistence(timeout: 10), "The new series isn't listed")
        // By name.
        let order = ["Dune, 0 books", "Earthsea, 1 book", "Empty Series, 0 books"]
        XCTAssertEqual(rows(app).allElementsBoundByIndex.map(\.label), order)
        try auditAccessibility(app)
    }

    /// The author name format (P4.3): the preview follows the choice, and so do the library and the Collections tab.
    @MainActor
    func testAuthorFormatPreviewsAndAppliesAppWide() throws {
        let app = launchInSettings()
        let row = app.collectionViews.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Author Names"))
            .firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertTrue(row.label.contains("As Stored"), row.label)
        row.tap()
        XCTAssertTrue(app.navigationBars["Author Names"].waitForExistence(timeout: 10))
        let preview = app.descendants(matching: .any).matching(identifier: "author-format-preview").firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        XCTAssertTrue(preview.label.contains("Ursula K. Le Guin"), preview.label)
        XCTAssertTrue(preview.label.contains("Stephenson, Neal"), preview.label)

        app.collectionViews.buttons["First Last"].tap()
        XCTAssertTrue(waitForLabel(preview, containing: "Neal Stephenson"), preview.label)
        XCTAssertTrue(preview.label.contains("Ursula K. Le Guin"), preview.label)

        app.collectionViews.buttons["Last, First"].tap()
        XCTAssertTrue(waitForLabel(preview, containing: "Le Guin, Ursula K."), preview.label)
        XCTAssertTrue(preview.label.contains("Stephenson, Neal"), preview.label)
        XCTAssertTrue(app.collectionViews.buttons["Last, First"].isSelected)
        try auditAccessibility(app)
        app.navigationBars["Author Names"].buttons.firstMatch.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertTrue(waitForLabel(row, containing: "Last, First"), row.label)

        app.tabBars.buttons["Library"].tap()
        let libraryBook = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "The Tombs of Atuan, Le Guin, Ursula K.")).firstMatch
        XCTAssertTrue(libraryBook.waitForExistence(timeout: 10), "The library doesn't use the new format")

        app.tabBars.buttons["Collections"].tap()
        let collectionBook = app.descendants(matching: .any).matching(identifier: "library-book")
            .matching(NSPredicate(format: "label == %@", "The Tombs of Atuan, Le Guin, Ursula K.")).firstMatch
        XCTAssertTrue(collectionBook.waitForExistence(timeout: 10), "The Collections tab doesn't use the new format")
    }

    @MainActor
    func testDarkModeManageCollectionsPassesAudit() throws {
        XCUIDevice.shared.appearance = .dark
        addTeardownBlock { @MainActor in XCUIDevice.shared.appearance = .light }
        // Lets the switch finish before the app launches, so the first screen isn't audited mid-change.
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let app = launchInSettings()
        tapSettingsButton(app, "Manage Collections")
        XCTAssertTrue(row(app, "Le Guin, 2 books").waitForExistence(timeout: 10))
        try auditAccessibility(app)
    }

    @MainActor
    private func launchInSettings() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestMode", "-UITestSeedBooks"]
        app.launch()
        let tab = app.tabBars.buttons["Settings"]
        XCTAssertTrue(tab.waitForExistence(timeout: 15))
        tab.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
        tapSettingsButton(app, "Library")
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: 10))
        return app
    }

    /// Scrolls the form until the button is on screen, then taps it.
    @MainActor
    private func tapSettingsButton(_ app: XCUIApplication, _ label: String) {
        // In the form: the tab bar has a "Library" button too.
        let button = app.collectionViews.buttons[label].firstMatch
        var swipes = 0
        while !(button.exists && button.isHittable), swipes < 5 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(button.isHittable, "\(label) isn't on screen")
        button.tap()
    }

    @MainActor
    private func rows(_ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: "manage-row")
    }

    @MainActor
    private func row(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        rows(app).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    @MainActor
    private func waitForLabel(_ element: XCUIElement, containing text: String) -> Bool {
        let deadline = Date().addingTimeInterval(10)
        repeat {
            if element.label.contains(text) { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        } while Date() < deadline
        return false
    }

    @MainActor
    private func waitForAbsence(_ element: XCUIElement) -> Bool {
        let deadline = Date().addingTimeInterval(10)
        repeat {
            if !element.exists { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        } while Date() < deadline
        return false
    }
}
