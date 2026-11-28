import XCTest

/// A book's long-press menu: Edit Details saves a title, Add to Collection adds and removes the book, and
/// Remove from Library asks first (P3.6).
final class LibraryMenuTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testMenuEditsCollectsAndRemoves() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestMode", "-UITestSeedBooks"]
        app.launch()
        let library = app.tabBars.buttons["Library"]
        XCTAssertTrue(library.waitForExistence(timeout: 15))
        library.tap()

        // A local import offers everything but the download items.
        let tombs = book(app, "The Tombs of Atuan")
        XCTAssertTrue(tombs.waitForExistence(timeout: 15))
        tombs.press(forDuration: 1.5)
        let edit = app.buttons["Edit Details"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5), "The menu didn't open")
        XCTAssertTrue(app.buttons["Add to Collection"].exists)
        XCTAssertTrue(app.buttons["Add to Series"].exists)
        XCTAssertTrue(app.buttons["Remove from Library"].exists)
        XCTAssertFalse(app.buttons["Download"].exists)
        XCTAssertFalse(app.buttons["Remove Download"].exists)
        edit.tap()
        // It wraps, so it is a text view rather than a text field.
        let title = app.descendants(matching: .any).matching(identifier: "details-title").firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5), "Edit Details didn't open")
        XCTAssertEqual(title.value as? String, "The Tombs of Atuan")
        try auditAccessibility(app)
        app.buttons["Cancel"].tap()
        XCTAssertFalse(title.waitForExistence(timeout: 2))

        // The placeholder book's empty title field gets a real title.
        book(app, "Unknown Title").press(forDuration: 1.5)
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText("Always Coming Home")
        app.buttons["Save"].tap()
        XCTAssertTrue(book(app, "Always Coming Home").waitForExistence(timeout: 10), "The title wasn't saved")

        // Tombs is in both seeded collections; take it out of Favourites.
        tombs.press(forDuration: 1.5)
        app.buttons["Add to Collection"].tap()
        let favourites = app.buttons["Favourites"]
        XCTAssertTrue(favourites.waitForExistence(timeout: 5), "Add to Collection didn't open")
        XCTAssertTrue(app.buttons["Le Guin"].isSelected)
        XCTAssertTrue(favourites.isSelected)
        try auditAccessibility(app)
        favourites.tap()
        XCTAssertTrue(waitUntil { !favourites.isSelected }, "Favourites is still checked")
        app.buttons["Done"].tap()
        XCTAssertFalse(favourites.waitForExistence(timeout: 2))
        tombs.press(forDuration: 1.5)
        app.buttons["Add to Collection"].tap()
        XCTAssertTrue(favourites.waitForExistence(timeout: 5))
        XCTAssertFalse(favourites.isSelected, "Tombs is still in Favourites")
        XCTAssertTrue(app.buttons["Le Guin"].isSelected)
        app.buttons["Done"].tap()

        // The seeded remote books are detached, so they can be removed, after a confirmation.
        let anathem = book(app, "Anathem")
        XCTAssertTrue(anathem.waitForExistence(timeout: 5))
        anathem.press(forDuration: 1.5)
        let remove = app.buttons["Remove from Library"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.tap()
        let confirm = app.sheets.buttons["Remove from Library"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "No confirmation")
        confirm.tap()
        XCTAssertTrue(waitUntil { !anathem.exists }, "Anathem is still in the library")
    }

    @MainActor
    private func book(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "library-book")
            .matching(NSPredicate(format: "label BEGINSWITH %@", "\(title), ")).firstMatch
    }

    @MainActor
    private func waitUntil(timeout: TimeInterval = 10, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return condition()
    }
}
