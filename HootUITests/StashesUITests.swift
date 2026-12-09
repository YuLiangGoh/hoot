import XCTest

/// Stashes in Changes and stash diff in the side panel (Phase 15).
/// On `mixed`, `infra` starts clean on `main` with 2 stashes (`Draft runbook notes` on `main` and
/// `WIP provider config` on `feat/terraform-v2`, which includes an untracked file).
@MainActor
final class StashesUITests: XCTestCase {
    private var app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        app.terminate()
    }

    private func launch() {
        app.launchArguments = ["-HootDemo", "mixed", "-HootOpenPopoverOnLaunch"]
        app.launch()
        let infra = element("repo-row-infra")
        XCTAssertTrue(infra.waitForExistence(timeout: 20))
        waitForLabel(infra, "in sync")
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func tap(_ element: XCUIElement) {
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

    func testInspectStashDiffAndApplyAndDrop() {
        launch()

        // Expand infra and unfold Stashes (2).
        tap(element("repo-row-infra"))
        let disclosure = element("stash-disclosure")
        XCTAssertTrue(disclosure.waitForExistence(timeout: 5))
        tap(disclosure)
        XCTAssertTrue(element("stash-list").waitForExistence(timeout: 5))

        // Click stash@{0} to inspect its diff in the side panel.
        let firstStash = element("stash-row-stash@{0}")
        XCTAssertTrue(firstStash.waitForExistence(timeout: 5))
        tap(firstStash)
        let panel = element("stash-panel")
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        XCTAssertTrue(element("stash-message").waitForExistence(timeout: 5))
        XCTAssertTrue(element("stash-diff-content").waitForExistence(timeout: 5))

        // Apply from the side panel keeps the stash and restores the change.
        tap(element("stash-panel-apply"))
        XCTAssertTrue(element("file-row-README.md").waitForExistence(timeout: 10))
        XCTAssertTrue(firstStash.exists)

        // Drop… confirms first and removes the stash, closing the side panel.
        tap(element("stash-panel-drop"))
        let dropButton = app.buttons["Drop Stash"].firstMatch
        XCTAssertTrue(dropButton.waitForExistence(timeout: 5))
        dropButton.click()
        XCTAssertTrue(panel.waitForNonExistence(timeout: 5))
        XCTAssertTrue(element("stash-row-stash@{1}").waitForNonExistence(timeout: 5))
    }

    func testStashChangesFromMoreMenuWithMessage() {
        launch()

        // Expand track-api (has 4 changed files) and stash them with a message.
        let trackAPI = element("repo-row-track-api")
        waitForLabel(trackAPI, "4 changed files")
        tap(trackAPI)
        let menu = element("repo-actions-menu")
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        tap(menu)

        let stashItem = app.menuItems["Stash Changes…"].firstMatch
        XCTAssertTrue(stashItem.waitForExistence(timeout: 5))
        stashItem.click()

        let field = app.textFields["stash-message-field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Save API work\r")
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))

        // Working tree becomes clean and Stashes section unfolds automatically with the new stash.
        waitForLabel(element("footer"), "Stashed changes on main.")
        XCTAssertTrue(element("stash-disclosure").waitForExistence(timeout: 10))
        XCTAssertTrue(element("stash-list").waitForExistence(timeout: 5), "stashes list should auto-expand after stashing")
        let stashRow = element("stash-row-stash@{0}")
        XCTAssertTrue(stashRow.waitForExistence(timeout: 5))
        waitForLabel(stashRow, "Save API work")
    }
}
