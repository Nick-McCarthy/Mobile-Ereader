import XCTest

extension XCTestCase {
    /// Waits (up to 15 s) until the library shows all four seed books (`-UITestSeedBooks`), then a moment more: they
    /// arrive one by one and the grid reorders as each lands, so a tap before then can hit a cell as it moves.
    @MainActor
    func waitForSeedBooks(_ app: XCUIApplication, count: Int = 4) {
        let books = app.descendants(matching: .any).matching(identifier: "library-book")
        let deadline = Date().addingTimeInterval(15)
        while books.count < count, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
    }

    /// Runs Xcode's accessibility audit and reports every issue at once, each with its element, so one CI run
    /// says everything there is to fix (finding F-F1). Reporting from inside the handler would stop at the
    /// first issue when `continueAfterFailure` is false.
    ///
    /// When the first pass finds issues, it waits two seconds and audits again, and reports what the second pass
    /// finds: on CI the first pass sometimes measures a screen mid-transition (colours half-way into Dark Mode, cells
    /// still laying out). A real issue is found by both passes. See docs/UI_SPEC.md#all-screens.
    ///
    /// `excluding` leaves out whole checks for a screen that tests them another way: the reader's drawer skips
    /// `.dynamicType` because `ReaderSettingsTests.testDrawerRowsGrowWithDynamicType` opens it at an accessibility
    /// size and checks every row grows.
    @MainActor
    func auditAccessibility(
        _ app: XCUIApplication,
        excluding excluded: XCUIAccessibilityAuditType = [],
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        // Up to three passes, 2 s apart: an issue that clears was the audit catching the screen mid-change.
        var issues = try auditIssues(app, excluding: excluded)
        var passes = 1
        while !issues.isEmpty, passes < 3 {
            RunLoop.current.run(until: Date().addingTimeInterval(2))
            issues = try auditIssues(app, excluding: excluded)
            passes += 1
        }
        if !issues.isEmpty {
            // What the audit saw, since issues without an element can't be placed otherwise.
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "Accessibility audit failure"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            // One line: xcbeautify shows only the first line of a failure message.
            let report = "\(issues.count) accessibility issue(s): " + issues.joined(separator: " | ")
            XCTFail(report, file: file, line: line)
        }
    }

    /// One audit pass: every issue that isn't excluded, described with its element.
    @MainActor
    private func auditIssues(
        _ app: XCUIApplication,
        excluding excluded: XCUIAccessibilityAuditType
    ) throws -> [String] {
        var issues: [String] = []
        let firstRow = Self.firstRowY(app)
        let lowerCells = Self.lowerBookCellFrames(app, firstRow: firstRow)
        let window = app.windows.firstMatch.frame
        try app.performAccessibilityAudit(for: XCUIAccessibilityAuditType.all.subtracting(excluded)) { issue in
            if Self.isKnownSystemIssue(issue) { return true }
            if Self.isOffScreenLazyCell(issue, firstRow: firstRow, lowerCells: lowerCells) { return true }
            if Self.isOutsideWindow(issue, window: window) { return true }
            if Self.isRowCheckedAtLargeType(issue) { return true }
            let element = issue.element.map { "\($0.elementType.rawValue) \"\($0.label)\" \($0.frame)" } ?? "no element"
            issues.append("\(issue.compactDescription) on \(element): \(issue.detailedDescription)")
            return true
        }
        return issues
    }

    /// The top of the first book cell, collection header, or manage row on screen, if any.
    @MainActor
    private static func firstRowY(_ app: XCUIApplication) -> CGFloat? {
        let ids = ["library-book", "collection-header", "manage-row", "licence-row", "comic", "chapter"]
        let first = app.descendants(matching: .any).matching(NSPredicate(format: "identifier IN %@", ids)).firstMatch
        return first.exists ? first.frame.minY : nil
    }

    /// The frames of the book cells below the first row, taken before the audit: the audit sometimes reports a cell's
    /// title or author rather than the cell itself.
    @MainActor
    private static func lowerBookCellFrames(_ app: XCUIApplication, firstRow: CGFloat?) -> [CGRect] {
        guard let firstRow else { return [] }
        return app.descendants(matching: .any).matching(identifier: "library-book").allElementsBoundByIndex
            .map(\.frame)
            .filter { $0.minY > firstRow + 1 }
    }

    /// A Dynamic Type report on an element that isn't inside the window: a lazy list or form has unloaded the row
    /// (it's off screen), so the audit couldn't measure it. Rows on screen are always checked (A2.4). The same for a
    /// contrast report on a row cut off by the window's edge: the audit samples colours the row doesn't show.
    @MainActor
    private static func isOutsideWindow(_ issue: XCUIAccessibilityAuditIssue, window: CGRect) -> Bool {
        guard issue.auditType == .dynamicType || issue.auditType == .contrast, let element = issue.element else {
            return false
        }
        guard element.exists else { return true }
        let frame = element.frame
        return frame.isEmpty || !window.insetBy(dx: -1, dy: -1).contains(frame)
    }

    /// The lowest rows of a short form, by label (or identifier, for text that changes): the Dynamic Type check grows
    /// the text above them until they're pushed below the window, the form unloads them, and the audit reports them
    /// as not supporting Dynamic Type although they were on screen before it. Each is checked instead by
    /// `SettingsStorageAboutTests.testLowestRowsGrowWithDynamicType`, which opens it at an accessibility text size;
    /// add a row here only with a check there (A2.4).
    static let rowsCheckedAtLargeType: Set<String> = [
        "Comic Sources", "Appearance", "Storage", "About & Privacy", "Privacy Policy", "Delete All App Data…",
        "reader-contrast",
    ]

    @MainActor
    private static func isRowCheckedAtLargeType(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        guard issue.auditType == .dynamicType, let element = issue.element else { return false }
        return rowsCheckedAtLargeType.contains(element.label) || rowsCheckedAtLargeType.contains(element.identifier)
    }

    /// The Dynamic Type check grows the text, which pushes lower rows off screen (book cells; the library's letter
    /// bars, P3.8; collection headers, *See All*, and empty-section messages; Settings' manage and licence rows),
    /// and the lazy grid or list then unloads them, so the audit can't measure them and reports "Dynamic Type font
    /// sizes are partially unsupported". The first row is the same view and is still checked, so only lower rows are skipped, along
    /// with text inside a lower book cell. Those rows are still checked for everything else (contrast, clipping,
    /// hit area, labels). See docs/UI_SPEC.md#all-screens.
    @MainActor
    private static func isOffScreenLazyCell(
        _ issue: XCUIAccessibilityAuditIssue,
        firstRow: CGFloat?,
        lowerCells: [CGRect]
    ) -> Bool {
        guard issue.auditType == .dynamicType, let element = issue.element else { return false }
        let rowIds = [
            "library-book", "collection-header", "see-all", "shelf-empty", "manage-row", "licence-row", "comic",
            "chapter",
        ]
        let letterBar = element.identifier.hasPrefix("library-letter-") && element.identifier != "library-letter-index"
        let isRow = rowIds.contains(element.identifier) || letterBar
        if let firstRow, isRow, element.frame.minY > firstRow + 1 { return true }
        return lowerCells.contains { $0.insetBy(dx: -1, dy: -1).contains(element.frame) }
    }

    /// Issues in UIKit's own search field that the app can't change: its clear button (×) is 20 pt, under the
    /// audit's minimum hit area, its text field is a few points tall mid-animation, and its fixed-height text field is reported as clipping at large Dynamic Type
    /// sizes. Each exclusion is listed in docs/UI_SPEC.md#all-screens.
    @MainActor
    private static func isKnownSystemIssue(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        switch issue.auditType {
        // Its text field is reported as a few points tall while the bar collapses or expands.
        case .hitRegion: issue.element?.label == "Clear text" || issue.element?.elementType == .searchField
        // The audit sometimes reports this one without an element, so match on its description too.
        case .textClipped:
            issue.element?.elementType == .searchField || issue.detailedDescription.contains("UISearchBarTextField")
        default: false
        }
    }
}
