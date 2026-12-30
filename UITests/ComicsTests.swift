import XCTest

/// The Comics tab (P7): the empty tab's guide, a linked folder's comics, a comic's chapters, the chapter viewer, and
/// unlinking comics without touching books. `-UITestLinkedComics` links a folder with "Moth Tales" (three chapters) and
/// "One Shot" (a loose file) at launch, through the same linking and sync the app uses.
final class ComicsTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testEmptyComicsExplainsTheFolderAndPassesAudit() throws {
        let app = launch(tab: "Comics", arguments: ["-UITestMode"])
        XCTAssertTrue(app.staticTexts["No Comics Yet"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Connect iCloud Drive"].exists)
        XCTAssertTrue(element(app, containing: "a CBZ file for each chapter").exists)
        attachScreenshot(app, named: "Comics, empty")
        try auditAccessibility(app)
    }

    @MainActor
    func testComicOpensItsChaptersAndPassesAudit() throws {
        let app = launch(tab: "Comics", arguments: ["-UITestMode", "-UITestLinkedComics"])
        let tales = comic(app, "Moth Tales")
        XCTAssertTrue(tales.waitForExistence(timeout: 30))
        XCTAssertEqual(tales.value as? String, "3 chapters")
        XCTAssertEqual(comic(app, "One Shot").value as? String, "1 chapter")
        attachScreenshot(app, named: "Comics grid")
        try auditAccessibility(app)

        tales.tap()
        let chapters = app.descendants(matching: .any).matching(identifier: "chapter")
        XCTAssertTrue(chapters.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(
            chapters.allElementsBoundByIndex.map(\.label), ["Chapter 1", "Chapter 2", "Chapter 10"])
        XCTAssertTrue(app.staticTexts["Moth Tales"].exists, "No title card")
        attachScreenshot(app, named: "Comic chapters")
        try auditAccessibility(app)

        app.navigationBars["Chapters"].buttons["Comics"].tap()
        XCTAssertTrue(tales.waitForExistence(timeout: 10))
    }

    @MainActor
    func testChapterViewerScrollsSwitchesChapterAndGoesBack() throws {
        let app = launch(tab: "Comics", arguments: ["-UITestMode", "-UITestLinkedComics"])
        let tales = comic(app, "Moth Tales")
        XCTAssertTrue(tales.waitForExistence(timeout: 30))
        tales.tap()
        let first = chapter(app, "Chapter 1")
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        first.tap()

        // The first page shows, with the bars.
        let page = app.webViews.images["Page 1 of 4"]
        XCTAssertTrue(page.waitForExistence(timeout: 45), "The chapter's pictures didn't appear")
        let menu = app.buttons["chapter-menu"]
        let backToTop = app.buttons["Back to Top"]
        XCTAssertTrue(menu.exists)
        XCTAssertEqual(menu.value as? String, "Chapter 1")
        XCTAssertTrue(backToTop.exists)
        XCTAssertGreaterThan(page.frame.width, app.windows.firstMatch.frame.width - 2, "Pages fill the width")
        attachScreenshot(app, named: "Comic chapter viewer")
        try auditAccessibility(app)

        // Scrolling hides the bars; the end of the chapter shows them again.
        app.swipeUp()
        XCTAssertTrue(backToTop.waitForNonExistence(timeout: 10), "Scrolling didn't hide the bars")
        let last = app.webViews.images["Page 4 of 4"]
        var swipes = 0
        while !backToTop.exists, swipes < 15 {
            app.swipeUp()
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            swipes += 1
        }
        XCTAssertTrue(backToTop.waitForExistence(timeout: 5), "The end didn't show Back to Top")
        XCTAssertTrue(last.isHittable)
        attachScreenshot(app, named: "Comic chapter end")

        backToTop.tap()
        let atTop = expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: page)
        wait(for: [atTop], timeout: 10)

        // The menu moves to another chapter.
        menu.tap()
        let tenth = app.buttons["Chapter 10"].firstMatch
        XCTAssertTrue(tenth.waitForExistence(timeout: 5))
        tenth.tap()
        let moved = expectation(for: NSPredicate(format: "value == %@", "Chapter 10"), evaluatedWith: menu)
        wait(for: [moved], timeout: 10)
        XCTAssertTrue(app.webViews.images["Page 1 of 4"].waitForExistence(timeout: 45))

        app.buttons["Back to Chapters"].tap()
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        let read = expectation(for: NSPredicate(format: "value == %@", "Downloaded, Read"), evaluatedWith: first)
        wait(for: [read], timeout: 10)
        XCTAssertTrue((chapter(app, "Chapter 10").value as? String)?.hasPrefix("Downloaded") == true)
        XCTAssertEqual(chapter(app, "Chapter 2").value as? String, "Not downloaded")
    }

    @MainActor
    func testUnlinkingComicsLeavesBooksLinked() throws {
        let app = launch(
            tab: "Settings", arguments: ["-UITestMode", "-UITestLinkedComics", "-UITestLinkedFolder"])
        XCTAssertTrue(element(app, containing: "UITest Books").waitForExistence(timeout: 15))
        app.collectionViews.buttons["Comic Sources"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Comic Sources"].waitForExistence(timeout: 10))
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "UITest Comics")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30))
        attachScreenshot(app, named: "Comic Sources")
        try auditAccessibility(app)

        row.tap()
        let unlink = app.buttons["Unlink…"]
        XCTAssertTrue(unlink.waitForExistence(timeout: 10))
        unlink.tap()
        XCTAssertTrue(element(app, containing: "Your books").waitForExistence(timeout: 10))
        app.buttons["Unlink"].tap()
        XCTAssertTrue(app.navigationBars["Comic Sources"].waitForExistence(timeout: 15))
        XCTAssertTrue(row.waitForNonExistence(timeout: 10))

        app.navigationBars["Comic Sources"].buttons["Settings"].tap()
        XCTAssertTrue(element(app, containing: "UITest Books").waitForExistence(timeout: 10), "Books were unlinked")
        app.tabBars.buttons["Comics"].tap()
        XCTAssertTrue(app.staticTexts["No Comics Yet"].waitForExistence(timeout: 10))
    }

    @MainActor
    private func comic(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'comic' AND label == %@", title)).firstMatch
    }

    @MainActor
    private func chapter(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'chapter' AND label == %@", title)).firstMatch
    }

    @MainActor
    private func element(_ app: XCUIApplication, containing text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    @MainActor
    private func attachScreenshot(_ app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func launch(tab name: String, arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        let tab = app.tabBars.buttons[name]
        XCTAssertTrue(tab.waitForExistence(timeout: 15))
        tab.tap()
        return app
    }
}
