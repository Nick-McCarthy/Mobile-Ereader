import XCTest

/// The *Sort* menu reorders the library, in both directions, with books that have no value kept last (P3.2).
final class LibrarySortTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testSortByTitleBothWays() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestMode", "-UITestSeedBooks"]
        app.launch()
        let library = app.tabBars.buttons["Library"]
        XCTAssertTrue(library.waitForExistence(timeout: 15))
        library.tap()
        XCTAssertTrue(books(app).firstMatch.waitForExistence(timeout: 15))

        choose(app, "Title")
        // "The" is ignored, and the placeholder title stays last.
        expectOrder(app, ["Anathem", "The Left Hand of Darkness", "The Tombs of Atuan", "Unknown Title"])

        choose(app, "Z to A")
        expectOrder(app, ["The Tombs of Atuan", "The Left Hand of Darkness", "Anathem", "Unknown Title"])

        // The list keeps the order. The audit runs here, not on the grid: the grid's lazy cells that larger type
        // pushes off screen are reported as not supporting Dynamic Type (see the P3.7 note in the action plan).
        app.navigationBars["Library"].buttons["View"].tap()
        app.buttons["List"].tap()
        XCTAssertTrue(app.cells.firstMatch.waitForExistence(timeout: 10))
        expectOrder(app, ["The Tombs of Atuan", "The Left Hand of Darkness", "Anathem", "Unknown Title"])
        try auditAccessibility(app)
    }

    /// Sorted by title or author, a letter bar heads each letter's books and an A–Z index runs down the right edge;
    /// other sorts have neither (P3.8).
    @MainActor
    func testLetterBarsAndIndex() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestMode", "-UITestSeedBooks"]
        app.launch()
        let library = app.tabBars.buttons["Library"]
        XCTAssertTrue(library.waitForExistence(timeout: 15))
        library.tap()
        XCTAssertTrue(books(app).firstMatch.waitForExistence(timeout: 15))
        let index = app.descendants(matching: .any)["library-letter-index"]

        // Recently Viewed, the default, has neither.
        XCTAssertFalse(index.exists)
        XCTAssertFalse(letterBar(app, "A").exists)

        choose(app, "Title")
        // Anathem, The Left Hand of Darkness, The Tombs of Atuan, and the placeholder title under #.
        for letter in ["A", "L", "T", "#"] {
            XCTAssertTrue(letterBar(app, letter).waitForExistence(timeout: 10), "No \(letter) bar")
        }
        XCTAssertTrue(index.waitForExistence(timeout: 5))
        // Tapping T, 20th of the 27 rows (A to Z, then #), keeps the library on screen with its T bar.
        index.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 19.5 / 27)).tap()
        XCTAssertTrue(letterBar(app, "T").isHittable)

        // By author: Le Guin twice under L, Stephenson under S, the placeholder author under #.
        choose(app, "Author")
        XCTAssertTrue(letterBar(app, "S").waitForExistence(timeout: 10))
        XCTAssertTrue(letterBar(app, "L").exists)
        XCTAssertFalse(letterBar(app, "A").exists)

        // The list has them too.
        app.navigationBars["Library"].buttons["View"].tap()
        app.buttons["List"].tap()
        XCTAssertTrue(letterBar(app, "S").waitForExistence(timeout: 10))
        XCTAssertTrue(index.exists)

        choose(app, "Publication Date")
        XCTAssertTrue(books(app).firstMatch.waitForExistence(timeout: 10))
        expectGone(letterBar(app, "S"))
        XCTAssertFalse(index.exists)
    }

    @MainActor
    private func letterBar(_ app: XCUIApplication, _ letter: String) -> XCUIElement {
        app.descendants(matching: .any)["library-letter-\(letter)"]
    }

    @MainActor
    private func expectGone(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 10), .completed, file: file, line: line)
    }

    @MainActor
    private func books(_ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: "library-book")
    }

    @MainActor
    private func choose(_ app: XCUIApplication, _ item: String) {
        app.navigationBars["Library"].buttons["Sort"].tap()
        let button = app.buttons[item]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "\(item) isn't in the Sort menu")
        button.tap()
    }

    /// Waits for the library to show the books in this order (it updates when the observation restarts).
    @MainActor
    private func expectOrder(
        _ app: XCUIApplication,
        _ titles: [String],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        var shown: [String] = []
        let deadline = Date().addingTimeInterval(15)
        repeat {
            shown = shownTitles(app, expecting: titles.count)
            if shown == titles { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        } while Date() < deadline
        XCTFail("Library order is \(shown), expected \(titles)", file: file, line: line)
    }

    /// The titles in the library, in order. The grid and list load books only as they scroll into view, and with
    /// the letter bars (P3.8) the last books start below the screen, so when fewer than `count` are loaded this
    /// scrolls down through the library, adding the titles it hasn't seen, then back to the top.
    @MainActor
    private func shownTitles(_ app: XCUIApplication, expecting count: Int) -> [String] {
        func loaded() -> [String] {
            books(app).allElementsBoundByIndex.map { $0.label.components(separatedBy: ", ").first ?? "" }
        }
        var titles = loaded()
        guard titles.count < count else { return titles }
        // The list is a collection view; the grid is a plain scroll view.
        let list = app.collectionViews.firstMatch
        let scroller = list.exists ? list : app.scrollViews.firstMatch
        var swipes = 0
        while titles.count < count, swipes < 4 {
            scroller.swipeUp()
            swipes += 1
            for title in loaded() where !titles.contains(title) {
                titles.append(title)
            }
        }
        // Two more than it took, so the library is back at the top: a row left at the navigation bar's edge sits
        // under its blur, which the audit that follows reads as low contrast.
        for _ in 0..<(swipes + 2) {
            scroller.swipeDown()
        }
        return titles
    }
}
