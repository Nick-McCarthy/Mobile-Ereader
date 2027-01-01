import XCTest

/// Settings › Book Sources (action plan P2.8): the service rows, and a linked iCloud folder's detail screen
/// with sync and unlink. `-UITestLinkedFolder` links an empty temporary folder at launch, because the system
/// folder picker can't be driven from a UI test.
final class BookSourcesTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testSettingsListsEveryServiceAndPassesAudit() throws {
        let app = launchInSettings(arguments: ["-UITestMode"])
        XCTAssertTrue(element(app, containing: "iCloud Drive / Files").waitForExistence(timeout: 15))
        XCTAssertTrue(element(app, containing: "Not linked").exists)
        XCTAssertTrue(element(app, containing: "Dropbox").exists)
        XCTAssertTrue(element(app, containing: "OneDrive").exists)
        XCTAssertTrue(element(app, containing: "Not available in this build").exists)
        XCTAssertFalse(app.buttons["Sync Now"].exists, "nothing is linked, so there is nothing to sync")
        try auditAccessibility(app)
    }

    @MainActor
    func testLinkedFolderSyncsAndUnlinks() throws {
        let app = launchInSettings(arguments: ["-UITestMode", "-UITestLinkedFolder"])
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "UITest Books")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        row.tap()

        app.buttons["Sync This Source"].tap()
        XCTAssertTrue(element(app, containing: "Books Found").waitForExistence(timeout: 30))
        try auditAccessibility(app)

        app.buttons["Unlink…"].tap()
        XCTAssertTrue(element(app, containing: "won't be changed").waitForExistence(timeout: 10))
        app.buttons["Unlink"].tap()

        // Back in Settings, with the folder gone.
        XCTAssertTrue(element(app, containing: "Not linked").waitForExistence(timeout: 15))
        XCTAssertFalse(row.exists)
    }

    /// The folder browser must follow the first sign-in, though the sign-in page is still closing when the result
    /// comes (P7.3: it sometimes didn't, and only a second sign-in linked OneDrive). Books and comics link apart.
    @MainActor
    func testFirstOneDriveSignInLinksBooksAndComics() throws {
        let app = launchInSettings(arguments: ["-UITestMode", "-UITestOneDrive"])
        linkWholeOneDrive(app)

        app.collectionViews.buttons["Comic Sources"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Comic Sources"].waitForExistence(timeout: 10))
        linkWholeOneDrive(app)
    }

    /// Signs in once and chooses the whole drive.
    @MainActor
    private func linkWholeOneDrive(_ app: XCUIApplication) {
        let row = app.collectionViews.buttons
            .matching(NSPredicate(format: "label CONTAINS 'OneDrive' AND label CONTAINS 'Not linked'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        if !row.isHittable { app.swipeUp(velocity: .slow) }
        row.tap()
        let signIn = app.buttons["Continue"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 10), "No sign-in page")
        signIn.tap()
        let whole = app.buttons["Use Whole OneDrive"]
        XCTAssertTrue(whole.waitForExistence(timeout: 10), "The folder browser didn't follow the sign-in")
        whole.tap()
        let linked = app.collectionViews.buttons
            .matching(NSPredicate(format: "label CONTAINS 'Whole OneDrive' AND NOT label BEGINSWITH 'Use'")).firstMatch
        XCTAssertTrue(linked.waitForExistence(timeout: 15), "OneDrive isn't shown as linked")
    }

    @MainActor
    private func element(_ app: XCUIApplication, containing text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    @MainActor
    private func launchInSettings(arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        let settings = app.tabBars.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        settings.tap()
        return app
    }
}
