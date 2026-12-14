import XCTest

/// The App Store screenshots (P6.5), taken by the *App Store screenshots* workflow on an iPhone 17 Pro and an iPhone
/// 17 Pro Max simulator (App Store Connect's medium and large iPhone sizes) with a clean status bar. The workflow builds public-domain books from Standard Ebooks' sources into a folder and passes
/// its path as `TEST_RUNNER_SCREENSHOT_BOOKS`; the app imports them at launch (`-UITestImportFolder`). Without that
/// folder the test is skipped, so ordinary CI runs don't take it. See docs/CI_AND_BUILD.md#app-store-screenshots.
final class AppStoreScreenshotTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testTakeAppStoreScreenshots() throws {
        guard let folder = ProcessInfo.processInfo.environment["SCREENSHOT_BOOKS"], !folder.isEmpty else {
            throw XCTSkip("No SCREENSHOT_BOOKS folder: the App Store screenshots workflow passes one")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-UITestMode", "-UITestImportFolder", folder]
        app.launch()
        let libraryTab = app.tabBars.buttons["Library"]
        XCTAssertTrue(libraryTab.waitForExistence(timeout: 20))
        libraryTab.tap()
        waitForImports(app)

        // The library by title, as a list with the letter bars and the A–Z index.
        choose(app, menu: "Sort", item: "Title")
        choose(app, menu: "View", item: "List")
        shoot(app, "1 Library list")

        // A page of text: the first chapter of Alice, near the top of the list by title, so no scrolling is needed.
        // Reached by turning pages, checked by the chapter the progress slider reports: on CI both a slider
        // adjustment and a jump from the contents were lost, leaving the title page showing.
        openBook(app, titled: "Alice")
        showBars(app)
        let slider = app.sliders["reader-progress-slider"]
        XCTAssertTrue(slider.waitForExistence(timeout: 10))
        XCTAssertTrue(waitUntil(timeout: 20) { slider.isEnabled }, "The book didn't finish laying out")
        // The bars may hide as a page turns, so they're shown again before the slider is read.
        func chapter() -> String {
            showBars(app)
            return slider.waitForExistence(timeout: 5) ? (slider.value as? String) ?? "" : ""
        }
        var turns = 0
        while !chapter().contains("Rabbit"), turns < 15 {
            app.swipeLeft()
            settle(1.5)
            turns += 1
        }
        XCTAssertTrue(chapter().contains("Rabbit"), "Turning pages didn't reach chapter I")
        hideBars(app)
        shoot(app, "5 Reader")

        // The Text & Layout drawer with the Sepia page, then the page in Sepia with the reader's tools.
        showBars(app)
        app.navigationBars.buttons["Text and Layout"].tap()
        let layout = app.segmentedControls.buttons["Layout"]
        XCTAssertTrue(layout.waitForExistence(timeout: 10))
        layout.tap()
        let sepia = app.buttons["Sepia"]
        XCTAssertTrue(sepia.waitForExistence(timeout: 5))
        sepia.tap()
        shoot(app, "6 Text and Layout")
        app.navigationBars["Text & Layout"].buttons["Done"].tap()
        settle(2)
        showBars(app)
        shoot(app, "7 Reader in Sepia")
        app.navigationBars.buttons["Library"].tap()

        // A grid of covers by publication date: no letter bars, so the screen is full. A new grid starts at the top.
        choose(app, menu: "View", item: "Grid")
        choose(app, menu: "Sort", item: "Publication Date")
        shoot(app, "2 Library grid")

        // Collections (from the folder's subfolders) and series (from the books' own metadata).
        app.tabBars.buttons["Collections"].tap()
        shoot(app, "3 Collections")
        let series = app.segmentedControls.buttons["Series"]
        XCTAssertTrue(series.waitForExistence(timeout: 10))
        series.tap()
        shoot(app, "4 Series")

        // The library in the Sepia appearance, as the grid it was left in.
        app.tabBars.buttons["Settings"].tap()
        let appearance = app.collectionViews.buttons["Appearance"].firstMatch
        XCTAssertTrue(appearance.waitForExistence(timeout: 10))
        appearance.tap()
        let sepiaAppearance = app.buttons["Sepia"]
        XCTAssertTrue(sepiaAppearance.waitForExistence(timeout: 10))
        sepiaAppearance.tap()
        libraryTab.tap()
        shoot(app, "8 Library in Sepia")
    }

    // MARK: Helpers

    /// Waits until every book is imported: the count of books on screen stops changing for three seconds.
    @MainActor
    private func waitForImports(_ app: XCUIApplication) {
        let books = app.descendants(matching: .any).matching(identifier: "library-book")
        XCTAssertTrue(books.firstMatch.waitForExistence(timeout: 60), "No books were imported")
        var last = -1
        var steady = Date()
        let deadline = Date().addingTimeInterval(90)
        while Date() < deadline {
            let count = books.count
            if count != last {
                last = count
                steady = Date()
            } else if Date().timeIntervalSince(steady) > 3 {
                return
            }
            settle(0.5)
        }
    }

    /// Picks an item from one of the library's toolbar menus (*Sort* or *View*).
    @MainActor
    private func choose(_ app: XCUIApplication, menu: String, item: String) {
        app.navigationBars["Library"].buttons[menu].tap()
        let button = app.buttons[item]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "\(item) isn't in the \(menu) menu")
        button.tap()
        settle(1)
    }

    /// Scrolls the library to the first book whose title starts with `title`, opens it, and waits for its text.
    @MainActor
    private func openBook(_ app: XCUIApplication, titled title: String) {
        let book = app.descendants(matching: .any).matching(identifier: "library-book")
            .matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        var swipes = 0
        while !(book.exists && book.isHittable), swipes < 8 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(book.isHittable, "No book titled \(title)…")
        book.tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 45), "The book didn't open")
        settle(3)
    }

    /// The bars show and hide with a tap in the middle of the page.
    @MainActor
    private func showBars(_ app: XCUIApplication) {
        let back = app.navigationBars.buttons["Library"]
        guard !back.exists else { return }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(back.waitForExistence(timeout: 5), "A tap didn't show the bars")
    }

    @MainActor
    private func hideBars(_ app: XCUIApplication) {
        let back = app.navigationBars.buttons["Library"]
        guard back.exists else { return }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(waitUntil(timeout: 5) { !back.exists }, "A tap didn't hide the bars")
        settle(1)
    }

    /// Keeps a screenshot of the whole screen, status bar included, named for the workflow's artifact.
    @MainActor
    private func shoot(_ app: XCUIApplication, _ name: String) {
        // Covers load and animations finish.
        settle(2.5)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "AppStore \(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            settle(0.25)
        }
        return condition()
    }

    private func settle(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }
}
