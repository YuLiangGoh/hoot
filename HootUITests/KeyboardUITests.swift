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
