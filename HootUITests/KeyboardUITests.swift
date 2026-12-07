import XCTest

/// Hoot with the keyboard alone (spec 8.4, 12): from the search field to a repository, open it,
/// write a message, commit, and back out, without the pointer.
@MainActor
final class KeyboardUITests: XCTestCase {
    private var app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        app.terminate()
    }

    func testCommitWithTheKeyboardAlone() {
        app.launchArguments = ["-HootDemo", "mixed", "-HootOpenPopoverOnLaunch"]
        app.launch()
        let row = element("repo-row-design-tokens")
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        waitForLabel(row, containing: "7 changed files")
        waitForLabel(element("repo-row-docs-site"), containing: "in sync")
        XCTAssertTrue(hasFocus(element("search-field")), "the popover opens with search focused")

        // ↓ from search walks the rows.
        for _ in 0 ..< 10 where !hasFocus(row) {
            app.typeKey(.downArrow, modifierFlags: [])
        }
        XCTAssertTrue(hasFocus(row), "↓ reaches design-tokens, and VoiceOver can tell")

        // Return opens it; Tab reaches the commit message.
        app.typeKey(.return, modifierFlags: [])
        let message = element("commit-message")
        XCTAssertTrue(message.waitForExistence(timeout: 3), "Return expands the repository")
        for _ in 0 ..< 30 where !hasFocus(message) {
            app.typeKey(.tab, modifierFlags: [])
        }
        XCTAssertTrue(hasFocus(message), "Tab reaches the commit message")

        app.typeText("Update tokens")
        app.typeKey(.return, modifierFlags: .command)
        waitForLabel(element("footer"), containing: "Committed to main.")
        XCTAssertTrue(app.staticTexts["No local changes"].waitForExistence(timeout: 3))

        // Esc collapses the repository, with focus back on its row; then closes the popover.
        for _ in 0 ..< 3 where element("commit-message").exists || app.staticTexts["No local changes"].exists {
            app.typeKey(.escape, modifierFlags: [])
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.5))
        }
        XCTAssertFalse(app.staticTexts["No local changes"].exists, "Esc collapses the repository")
        XCTAssertTrue(hasFocus(row), "focus is back on the row")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.dialogs["hoot-popover"].waitForNonExistence(timeout: 3), "Esc closes the popover")
    }

    /// With System Settings → Keyboard → Keyboard navigation on, Tab reaches every control: the
    /// filter chips from search, then in an expanded repository the tabs, each file's checkbox, the
    /// message, More and Open in…. Skipped when it's off (macOS's default): Tab then visits only
    /// text fields and the rows, and the rest have shortcuts.
    func testTabReachesEveryControlWithKeyboardNavigation() throws {
        let mode = UserDefaults.standard.integer(forKey: "AppleKeyboardUIMode")
        try XCTSkipUnless(mode & 2 != 0, "Keyboard navigation is off in System Settings")
        app.launchArguments = ["-HootDemo", "mixed", "-HootOpenPopoverOnLaunch"]
        app.launch()
        let row = element("repo-row-track-api")
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        waitForLabel(element("repo-row-docs-site"), containing: "in sync")

        var visited: [String] = []
        func tab(_ count: Int) {
            for _ in 0 ..< count {
                app.typeKey(.tab, modifierFlags: [])
                let focused = app.descendants(matching: .any)
                    .matching(NSPredicate(format: "hasKeyboardFocus == true")).allElementsBoundByIndex
                visited += focused.map { $0.identifier.isEmpty ? $0.label : $0.identifier }
            }
        }
        tab(4)
        for chip in ["All", "Changed, 2", "Needs push, 3", "Needs pull, 2"] {
            XCTAssertTrue(visited.contains(chip), "Tab reaches the \(chip) chip: \(visited)")
        }

        app.typeKey("f", modifierFlags: .command)
        for _ in 0 ..< 10 where !hasFocus(row) {
            app.typeKey(.downArrow, modifierFlags: [])
        }
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(element("commit-message").waitForExistence(timeout: 3))
        visited = []
        tab(12)
        let expected = [
            "Changes, 4", "History", "Include all files in commit", "Include README.md in commit",
            "Include src/routes/user.ts in commit", "commit-message", "repo-actions-menu", "VS Code", "Finder",
        ]
        for control in expected {
            XCTAssertTrue(visited.contains(control), "Tab reaches \(control): \(visited)")
        }
    }

    private func hasFocus(_ element: XCUIElement) -> Bool {
        (element.value(forKey: "hasKeyboardFocus") as? Bool) == true
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func waitForLabel(_ element: XCUIElement, containing value: String, timeout: TimeInterval = 20) {
        let predicate = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", value, value)
        wait(for: [expectation(for: predicate, evaluatedWith: element)], timeout: timeout)
    }
}
