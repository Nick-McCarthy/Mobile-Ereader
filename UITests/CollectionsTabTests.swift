import XCTest

/// The Collections tab (P4.1): collections and series as collapsible sections with *See All*, creating, renaming,
/// and deleting them, and accessibility audits of each screen in light and Dark Mode.
final class CollectionsTabTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testCollectionsCollapseAndSeeAll() throws {
        let app = launchOnCollectionsTab()
        let leGuin = header(app, "Le Guin, 2 books")
        XCTAssertTrue(leGuin.waitForExistence(timeout: 10), "No Le Guin section")
        let order = ["Le Guin, 2 books", "Favourites, 1 book"]
        XCTAssertEqual(headers(app).allElementsBoundByIndex.map(\.label), order)
        XCTAssertTrue(waitForBookCount(app, 3))
        try auditAccessibility(app)

        leGuin.tap()
        XCTAssertTrue(waitForBookCount(app, 1), "Collapsing Le Guin didn't hide its two books")
        XCTAssertEqual(leGuin.value as? String, "Collapsed")
        leGuin.tap()
        XCTAssertTrue(waitForBookCount(app, 3))

        let seeAll = app.buttons["See All in Le Guin"]
        XCTAssertTrue(seeAll.waitForExistence(timeout: 5))
        seeAll.tap()
        XCTAssertTrue(app.navigationBars["Le Guin"].waitForExistence(timeout: 10), "See All didn't open the grid")
        XCTAssertTrue(waitForBookCount(app, 2))
        try auditAccessibility(app)
    }

    @MainActor
    func testCreateRenameAndDeleteCollection() throws {
        let app = launchOnCollectionsTab()
        XCTAssertTrue(header(app, "Le Guin, 2 books").waitForExistence(timeout: 10))

        app.navigationBars["Collections"].buttons["New Collection"].tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Sci-Fi")
        app.alerts.buttons["Create"].tap()
        let created = header(app, "Sci-Fi, 0 books")
        XCTAssertTrue(created.waitForExistence(timeout: 10), "The new collection didn't appear")

        // The header's long-press menu, which has the same items as its swipe actions.
        created.press(forDuration: 1.5)
        let rename = app.buttons["Rename"]
        XCTAssertTrue(rename.waitForExistence(timeout: 5))
        rename.tap()
        let renameField = app.alerts.textFields.firstMatch
        XCTAssertTrue(renameField.waitForExistence(timeout: 5))
        XCTAssertEqual(renameField.value as? String, "Sci-Fi")
        renameField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6) + "Science Fiction")
        app.alerts.buttons["Rename"].tap()
        let renamed = header(app, "Science Fiction, 0 books")
        XCTAssertTrue(renamed.waitForExistence(timeout: 10), "The collection wasn't renamed")

        // A name already in use (ignoring case) is explained, not saved.
        app.navigationBars["Collections"].buttons["New Collection"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("le guin")
        app.alerts.buttons["Create"].tap()
        XCTAssertTrue(app.alerts["Couldn't Save"].waitForExistence(timeout: 10))
        app.alerts.buttons["OK"].tap()

        renamed.press(forDuration: 1.5)
        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        let confirm = app.sheets.buttons["Delete Collection"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(waitForAbsence(renamed), "The collection wasn't deleted")
        // Its books stay: the other collections are unchanged.
        XCTAssertTrue(header(app, "Le Guin, 2 books").exists)
    }

    @MainActor
    func testSeriesShowNumbersAndPassAudit() throws {
        let app = launchOnCollectionsTab()
        XCTAssertTrue(header(app, "Le Guin, 2 books").waitForExistence(timeout: 10))
        app.segmentedControls.buttons["Series"].tap()

        let earthsea = header(app, "Earthsea, 1 book")
        XCTAssertTrue(earthsea.waitForExistence(timeout: 10), "No Earthsea section")
        let order = ["Earthsea, 1 book", "Empty Series, 0 books"]
        XCTAssertEqual(headers(app).allElementsBoundByIndex.map(\.label), order)
        XCTAssertTrue(book(app, "The Tombs of Atuan, Ursula K. Le Guin, #2").exists, "Tombs isn't labelled #2")
        try auditAccessibility(app)
    }

    @MainActor
    func testReorderSheetPassesAudit() throws {
        let app = launchOnCollectionsTab()
        XCTAssertTrue(header(app, "Le Guin, 2 books").waitForExistence(timeout: 10))
        app.navigationBars["Collections"].buttons["Reorder"].tap()
        XCTAssertTrue(app.navigationBars["Reorder Collections"].waitForExistence(timeout: 10))
        try auditAccessibility(app)
        app.navigationBars["Reorder Collections"].buttons["Done"].tap()
        XCTAssertTrue(header(app, "Le Guin, 2 books").waitForExistence(timeout: 10))
    }

    @MainActor
    func testDarkModeCollectionsPassAudit() throws {
        XCUIDevice.shared.appearance = .dark
        // Lets the switch finish before the app launches, so the first screen isn't audited mid-change.
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        addTeardownBlock { @MainActor in XCUIDevice.shared.appearance = .light }
        let app = launchOnCollectionsTab()
        XCTAssertTrue(header(app, "Le Guin, 2 books").waitForExistence(timeout: 10))
        try auditAccessibility(app)
        app.segmentedControls.buttons["Series"].tap()
        XCTAssertTrue(header(app, "Earthsea, 1 book").waitForExistence(timeout: 10))
        try auditAccessibility(app)
    }

    @MainActor
    private func launchOnCollectionsTab() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestMode", "-UITestSeedBooks"]
        app.launch()
        let tab = app.tabBars.buttons["Collections"]
        XCTAssertTrue(tab.waitForExistence(timeout: 15))
        tab.tap()
        return app
    }

    @MainActor
    private func books(_ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: "library-book")
    }

    @MainActor
    private func book(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        books(app).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    @MainActor
    private func headers(_ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: "collection-header")
    }

    @MainActor
    private func header(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        headers(app).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    @MainActor
    private func waitForBookCount(_ app: XCUIApplication, _ count: Int) -> Bool {
        let deadline = Date().addingTimeInterval(10)
        repeat {
            if books(app).count == count { return true }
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
