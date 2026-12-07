import XCTest

/// A library of 5 000 books (P6.2): scrolling the grid and the list, searching, and launching. XCTest records
/// the time, CPU, and memory each takes in the test log and the `.xcresult`; they aren't pass or fail, because a
/// shared CI simulator's numbers don't predict a phone's. What fails is the library not keeping up: books not
/// shown, a search that doesn't finish, or the app not responding after a scroll.
final class LibraryPerformanceTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testScrollingFiveThousandBooks() throws {
        // Four rounds of 16 swipes (the first isn't counted) take 5–6 minutes on CI, past the 300 s each test is
        // allowed there (ci.yml); one stopped for it fails the run, though xcbeautify still shows it passed.
        executionTimeAllowance = 600
        let app = launchWithManyBooks()
        let grid = app.scrollViews.firstMatch
        let options = XCTMeasureOptions()
        options.iterationCount = 3
        let metrics: [any XCTMetric] = [
            XCTClockMetric(),
            XCTCPUMetric(application: app),
            XCTMemoryMetric(application: app),
        ]
        measure(metrics: metrics, options: options) {
            for _ in 0..<8 { grid.swipeUp(velocity: .fast) }
            for _ in 0..<8 { grid.swipeDown(velocity: .fast) }
        }
        // Still responding, and still showing books.
        XCTAssertTrue(books(app).firstMatch.waitForExistence(timeout: 5))

        app.navigationBars["Library"].buttons["View"].tap()
        app.buttons["List"].tap()
        let list = app.collectionViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        for _ in 0..<8 { list.swipeUp(velocity: .fast) }
        XCTAssertTrue(app.cells.firstMatch.waitForExistence(timeout: 5), "The list stopped showing books")
    }

    @MainActor
    func testSearchingFiveThousandBooks() throws {
        let app = launchWithManyBooks()
        let grid = app.scrollViews.firstMatch
        grid.swipeDown()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("Book 4999")
        // Only "Book 4999" has that whole number; prefixes match, so it's the only book shown.
        let found = books(app).matching(NSPredicate(format: "label BEGINSWITH %@", "Book 4999,"))
        XCTAssertTrue(found.firstMatch.waitForExistence(timeout: 10), "The search didn't find the last book")
        XCTAssertTrue(waitUntil(timeout: 10) { self.books(app).count == 1 }, "The search shows other books")
    }

    @MainActor
    func testLaunch() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestMode", "-UITestSeedBooks"]
        let options = XCTMeasureOptions()
        options.iterationCount = 3
        measure(metrics: [XCTApplicationLaunchMetric(waitUntilResponsive: true)], options: options) {
            app.launch()
        }
        XCTAssertTrue(app.tabBars.buttons["Library"].waitForExistence(timeout: 15))
    }

    @MainActor
    private func launchWithManyBooks() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestMode", "-UITestManyBooks"]
        app.launch()
        let library = app.tabBars.buttons["Library"]
        XCTAssertTrue(library.waitForExistence(timeout: 15))
        library.tap()
        // Sorted by Recently Viewed: none has been opened, so the newest added comes first.
        XCTAssertTrue(books(app).firstMatch.waitForExistence(timeout: 30), "The 5 000 books didn't show")
        return app
    }

    @MainActor
    private func books(_ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: "library-book")
    }

    @MainActor
    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        } while Date() < deadline
        return condition()
    }
}
