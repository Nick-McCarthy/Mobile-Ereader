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
        XCTAssertEqual(chapter(app, "Chapter 2").value as? String, "Not downloaded")
        first.tap()

        // The first page shows, with the controls.
        let page = app.webViews.images["Page 1 of 4"]
        XCTAssertTrue(page.waitForExistence(timeout: 45), "The chapter's pictures didn't appear")
        let menu = app.buttons["chapter-menu"]
        let backToTop = app.buttons["Back to Top"]
        XCTAssertTrue(menu.exists)
        XCTAssertEqual(menu.value as? String, "Chapter 1")
        XCTAssertTrue(backToTop.exists)
        XCTAssertGreaterThan(page.frame.width, app.windows.firstMatch.frame.width - 2, "Pages fill the width")
        // The arrows are at the bottom in the middle, with the chapter's number between them.
        let previous = app.buttons["Previous Chapter"]
        let next = app.buttons["Next Chapter"]
        let number = app.staticTexts["chapter-number"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        XCTAssertEqual(next.value as? String, "Chapter 2")
        XCTAssertFalse(previous.exists, "There's nothing before the first chapter")
        XCTAssertEqual(number.label, "Chapter 1")
        // Small buttons, with no bar behind them.
        let back = app.buttons["Back to Chapters"]
        let window = app.windows.firstMatch.frame
        for control in [back, menu, backToTop, next, number] {
            XCTAssertLessThan(control.frame.width, 60, "\(control) isn't small")
            XCTAssertLessThan(control.frame.height, 60, "\(control) isn't small")
        }
        XCTAssertLessThan(back.frame.maxX, window.width / 4, "Back isn't on the left")
        XCTAssertLessThan(back.frame.maxY, window.height / 4, "Back isn't at the top")
        XCTAssertGreaterThan(menu.frame.minX, window.width * 3 / 4, "The chapter menu isn't on the right")
        XCTAssertLessThan(menu.frame.maxY, window.height / 4, "The chapter menu isn't at the top")
        XCTAssertGreaterThan(backToTop.frame.minX, window.width * 3 / 4, "Back to Top isn't on the right")
        XCTAssertGreaterThan(backToTop.frame.minY, window.height * 3 / 4, "Back to Top isn't at the bottom")
        XCTAssertEqual(number.frame.midX, window.midX, accuracy: 3, "The number isn't in the middle")
        XCTAssertGreaterThan(number.frame.minY, window.height * 3 / 4, "The number isn't at the bottom")
        XCTAssertGreaterThanOrEqual(next.frame.minX, number.frame.maxX, "Next isn't after the number")
        XCTAssertLessThanOrEqual(next.frame.maxX, backToTop.frame.minX, "Next overlaps Back to Top")
        attachScreenshot(app, named: "Comic chapter viewer")
        try auditAccessibility(app)

        // Scrolling hides the controls; the end of the chapter shows them again.
        app.swipeUp()
        XCTAssertTrue(backToTop.waitForNonExistence(timeout: 10), "Scrolling didn't hide the controls")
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

        // Next opens the chapter after, which has to be downloaded first.
        next.tap()
        let second = expectation(for: NSPredicate(format: "value == %@", "Chapter 2"), evaluatedWith: menu)
        wait(for: [second], timeout: 10)
        XCTAssertTrue(page.waitForExistence(timeout: 45), "The next chapter didn't download and open")
        XCTAssertEqual(number.label, "Chapter 2")
        XCTAssertLessThanOrEqual(previous.frame.maxX, number.frame.minX, "Previous isn't before the number")
        attachScreenshot(app, named: "Comic chapter arrows")

        // The menu moves to another chapter.
        menu.tap()
        let tenth = app.buttons["Chapter 10"].firstMatch
        XCTAssertTrue(tenth.waitForExistence(timeout: 5))
        tenth.tap()
        let moved = expectation(for: NSPredicate(format: "value == %@", "Chapter 10"), evaluatedWith: menu)
        wait(for: [moved], timeout: 10)
        XCTAssertTrue(page.waitForExistence(timeout: 45))
        XCTAssertFalse(next.exists, "There's nothing after the last chapter")

        previous.tap()
        let returned = expectation(for: NSPredicate(format: "value == %@", "Chapter 2"), evaluatedWith: menu)
        wait(for: [returned], timeout: 10)
        XCTAssertTrue(page.waitForExistence(timeout: 45))

        back.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        let read = expectation(for: NSPredicate(format: "value == %@", "Downloaded, Read"), evaluatedWith: first)
        wait(for: [read], timeout: 10)
        XCTAssertTrue((chapter(app, "Chapter 10").value as? String)?.hasPrefix("Downloaded") == true)
        XCTAssertTrue((chapter(app, "Chapter 2").value as? String)?.hasPrefix("Downloaded") == true)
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
        // Growing the text pushes the lower rows off screen, so `testComicSourcesRowsGrowWithDynamicType` checks that.
        try auditAccessibility(app, excluding: .dynamicType)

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
    func testComicSourcesRowsGrowWithDynamicType() throws {
        let app = launch(
            tab: "Settings",
            arguments: [
                "-UITestMode", "-UITestLinkedComics", "-UIPreferredContentSizeCategoryName",
                "UICTContentSizeCategoryAccessibilityXXXL",
            ])
        let form = app.collectionViews.firstMatch
        XCTAssertTrue(form.waitForExistence(timeout: 10))
        let link = form.buttons["Comic Sources"].firstMatch
        scroll(form, to: link)
        link.tap()
        XCTAssertTrue(app.navigationBars["Comic Sources"].waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, containing: "UITest Comics").waitForExistence(timeout: 30))

        // Each is well under its height here at the default size: about 60, 40, 40, 20, 20, and 20 points.
        let rows: [(String, CGFloat)] = [
            ("UITest Comics", 120), ("Dropbox", 50), ("OneDrive", 50), ("Sync Now", 45),
            ("App Access is Read-Only", 45), ("How to Set Up Your Folder", 45),
        ]
        for (label, height) in rows {
            let row = form.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
            scroll(form, to: row)
            XCTAssertGreaterThan(row.frame.height, height, "\(label) didn't grow with Dynamic Type")
        }
    }

    /// Scrolls the form, a little at a time, until the element is on screen.
    @MainActor
    private func scroll(_ form: XCUIElement, to element: XCUIElement) {
        var swipes = 0
        while !(element.exists && element.isHittable), swipes < 12 {
            form.swipeUp(velocity: .slow)
            swipes += 1
        }
        XCTAssertTrue(element.isHittable, "Not on screen: \(element)")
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
