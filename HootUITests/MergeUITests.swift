import XCTest

/// Merge Into Current Branch… (Phase 22) on the `merge` demo: web-app on `main` with `docs/changelog`
/// (fast-forwards), `feature/login` (merges with a merge commit) and `feature/theme` (conflicts).
@MainActor
final class MergeUITests: XCTestCase {
    private var app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        app.terminate()
    }

    private func launch(appearance: String) {
        app.launchArguments = [
            "-HootDemo", "merge", "-HootOpenPopoverOnLaunch", "-appearance", appearance,
            "-HootDefaultsSuite", "io.github.yulianggoh.hoot.uitests.merge.\(UUID().uuidString)",
        ]
        app.launch()
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "\(element) exists")
        waitUntilStill(element)
        element.hover()
        element.click()
    }

    private func waitUntilStill(_ element: XCUIElement) {
        var frame = element.frame
        var stillFor = 0
        for _ in 0 ..< 40 where stillFor < 3 {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
            let now = element.frame
            stillFor = now == frame ? stillFor + 1 : 0
            frame = now
        }
    }

    private func waitForLabel(_ element: XCUIElement, _ text: String, timeout: TimeInterval = 20) {
        let predicate = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)
        wait(for: [expectation(for: predicate, evaluatedWith: element)], timeout: timeout)
    }

    private func waitForGone(_ element: XCUIElement, timeout: TimeInterval = 10) {
        wait(for: [expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: element)], timeout: timeout)
    }

    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Expands web-app and opens its branch switcher.
    private func openSwitcher() {
        let row = element("repo-row-web-app")
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        if !element("branch-button").exists {
            tap(row)
        }
        tap(element("branch-button"))
        XCTAssertTrue(element("branch-search-field").waitForExistence(timeout: 5))
    }

    /// The switcher's context menu item on `branch`.
    private func mergeFromMenu(_ branch: String) {
        let row = element("branch-row-\(branch)")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        waitUntilStill(row)
        row.hover()
        row.rightClick()
        let item = app.menuItems["Merge “\(branch)” into main…"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.click()
        XCTAssertTrue(element("merge-sheet").waitForExistence(timeout: 5))
    }

    func testMergeFromSwitcherLight() {
        runMerge(appearance: "Light")
    }

    func testMergeFromSwitcherDark() {
        runMerge(appearance: "Dark")
    }

    /// ⌥-click fast-forwards docs/changelog; the context menu merges feature/login with a merge commit.
    private func runMerge(appearance: String) {
        launch(appearance: appearance)
        openSwitcher()

        let changelog = element("branch-row-docs/changelog")
        XCTAssertTrue(changelog.waitForExistence(timeout: 10))
        waitUntilStill(changelog)
        changelog.hover()
        XCUIElement.perform(withKeyModifiers: .option) { changelog.click() }
        XCTAssertTrue(element("merge-sheet").waitForExistence(timeout: 5), "⌥-click asks how to merge")
        waitForLabel(element("merge-summary"), "1 commit from docs/changelog · main can fast-forward")
        XCTAssertTrue(element("merge-no-message").exists, "a fast-forward has no message")
        tap(element("merge-button"))
        waitForLabel(element("footer"), "Fast-forwarded main to docs/changelog.")
        waitForGone(element("merge-sheet"))

        openSwitcher()
        mergeFromMenu("feature/login")
        waitForLabel(element("merge-summary"), "3 commits from feature/login")
        let commits = element("merge-commits")
        XCTAssertTrue(commits.exists)
        let rows = commits.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'merge-commit-'"))
        XCTAssertEqual(rows.count, 3, "incoming commits are listed")
        let fastForwardOnly = element("merge-mode-fastForwardOnly")
        XCTAssertTrue(fastForwardOnly.exists)
        XCTAssertTrue(fastForwardOnly.label.contains("unavailable"), "can't fast-forward: says why")
        let message = element("merge-message")
        XCTAssertTrue(message.exists)
        XCTAssertEqual(message.value as? String, "Merge branch 'feature/login' into main")
        attach("merge-sheet-\(appearance)")
        tap(element("merge-button"))
        waitForLabel(element("footer"), "Merged feature/login into main, ")
        waitForGone(element("merge-sheet"))
    }

    func testConflictKeepTheirsCommitLight() {
        runConflict(appearance: "Light")
    }

    func testConflictKeepTheirsCommitDark() {
        runConflict(appearance: "Dark")
    }

    /// feature/theme conflicts in src/theme.css: Keep Theirs, then Commit finishes the merge.
    private func runConflict(appearance: String) {
        launch(appearance: appearance)
        openSwitcher()
        mergeFromMenu("feature/theme")
        tap(element("merge-button"))
        waitForLabel(element("footer"), "The merge stopped with conflicts in 1 file.")
        let notice = element("operation-notice")
        XCTAssertTrue(notice.waitForExistence(timeout: 10))
        XCTAssertTrue(element("abort-merge-button").exists)
        XCTAssertTrue(element("file-row-src/theme.css").exists)
        let markResolved = element("mark-resolved-src/theme.css")
        XCTAssertTrue(markResolved.exists)
        XCTAssertFalse(markResolved.isEnabled, "conflict markers are still in the file")
        XCTAssertEqual(element("commit-message").value as? String, "Merge branch 'feature/theme' into main")
        attach("merge-conflict-\(appearance)")

        // Its diff is ours beside theirs.
        tap(element("file-row-src/theme.css"))
        XCTAssertTrue(element("diff-lines").waitForExistence(timeout: 5))
        let lines = element("diff-lines")
        let pair = lines.descendants(matching: .any)
            .matching(NSPredicate(
                format: "value == %@",
                "Removed, line 2:   --accent: #2255dd;; Added, line 2:   --accent: #ff6633;"
            )).firstMatch
        XCTAssertTrue(pair.waitForExistence(timeout: 5), "ours faces theirs")
        XCTAssertTrue(lines.descendants(matching: .any)["Ours · main, Theirs · feature/theme"].exists, "columns are named")
        app.typeKey(.escape, modifierFlags: [])

        tap(element("keep-theirs-src/theme.css"))
        waitForLabel(element("footer"), "Kept theirs for theme.css.")
        waitForGone(element("keep-theirs-src/theme.css"))
        tap(element("commit-button"))
        waitForLabel(element("footer"), "Committed to main.")
        waitForGone(notice)
    }

    func testAbortMerge() {
        launch(appearance: "Light")
        openSwitcher()
        mergeFromMenu("feature/theme")
        tap(element("merge-button"))
        XCTAssertTrue(element("operation-notice").waitForExistence(timeout: 10))
        tap(element("abort-merge-button"))
        let abort = app.buttons["Abort Merge"].firstMatch
        XCTAssertTrue(abort.waitForExistence(timeout: 5), "asks first")
        abort.click()
        waitForLabel(element("footer"), "Aborted the merge. main is back to how it was.")
        waitForGone(element("operation-notice"))
    }

    func testAccessibilityAudit() throws {
        launch(appearance: "Light")
        openSwitcher()
        mergeFromMenu("feature/login")
        waitForLabel(element("merge-summary"), "3 commits")
        var issues: [String] = []
        let audit: (XCUIAccessibilityAuditIssue) -> Bool = { issue in
            // As in AccessibilityUITests: contrast is checked on the tokens (ContrastTests), and macOS
            // reports menus' and help tags' own elements.
            guard let element = issue.element, element.frame != .zero else { return true }
            switch (issue.auditType, element.elementType) {
            case (.contrast, _), (.action, .popUpButton), (.action, .menuButton),
                 (.sufficientElementDescription, .valueIndicator), (.sufficientElementDescription, .helpTag):
                return true
            default:
                issues.append("\(issue.auditType.rawValue) \(issue.compactDescription) — \(element.identifier) \(element.label)")
                return true
            }
        }
        try app.performAccessibilityAudit(audit)

        // The conflict state: notice, conflict actions and the commit field.
        tap(element("merge-cancel-button"))
        openSwitcher()
        mergeFromMenu("feature/theme")
        tap(element("merge-button"))
        XCTAssertTrue(element("keep-ours-src/theme.css").waitForExistence(timeout: 10))
        try app.performAccessibilityAudit(audit)
        XCTAssertEqual(issues, [])
    }
}
