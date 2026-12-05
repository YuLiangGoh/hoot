import XCTest

/// The expanded repository's Changes tab against real fixture repositories (`-HootDemo mixed`):
/// choosing files, committing, Commit & Push, Pull, and Discard with its confirmation.
@MainActor
final class ChangesUITests: XCTestCase {
    private var app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        app.terminate()
    }

    private func launch(appearance: String = "light") {
        app.launchArguments = ["-HootDemo", "mixed", "-HootOpenPopoverOnLaunch", "-appearance", appearance]
        app.launch()
    }

    private var popover: XCUIElement {
        app.dialogs["hoot-popover"]
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func row(_ name: String) -> XCUIElement {
        element("repo-row-\(name)")
    }

    private func waitForLabel(_ element: XCUIElement, containing value: String, timeout: TimeInterval = 15) {
        let predicate = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", value, value)
        wait(for: [expectation(for: predicate, evaluatedWith: element)], timeout: timeout)
    }

    private func expand(_ name: String) {
        XCTAssertTrue(row(name).waitForExistence(timeout: 20))
        row(name).click()
    }

    func testCommitAndPushTheSelectedFilesLight() {
        commitAndPush(appearance: "light")
    }

    func testCommitAndPushTheSelectedFilesDark() {
        commitAndPush(appearance: "dark")
    }

    private func commitAndPush(appearance: String) {
        launch(appearance: appearance)
        expand("track-api")
        let message = element("commit-message")
        XCTAssertTrue(message.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["4 files"].exists)
        XCTAssertFalse(element("commit-push-button").isEnabled, "no message yet")
        attach("changes-\(appearance)")

        // Leave README.md out of the commit.
        app.checkBoxes["Include README.md in commit"].click()
        XCTAssertTrue(app.staticTexts["3 of 4 files selected"].waitForExistence(timeout: 2))
        message.click()
        message.typeText("Add user routes")
        XCTAssertTrue(element("commit-push-button").isEnabled)
        attach("changes-ready-\(appearance)")

        element("commit-push-button").click()
        waitForLabel(element("footer"), containing: "Committed and pushed to origin/main.")
        XCTAssertEqual(row("track-api").label, "track-api, branch main, 1 changed file, in sync with origin")
        XCTAssertEqual(message.value as? String ?? "", "", "the message clears after committing")
        XCTAssertTrue(app.staticTexts["1 file"].waitForExistence(timeout: 3), "README.md is still there to commit")
        attach("committed-\(appearance)")
    }

    func testCommitWithTheKeyboardThenPush() {
        launch()
        expand("design-tokens")
        let message = element("commit-message")
        XCTAssertTrue(message.waitForExistence(timeout: 3))
        message.click()
        message.typeText("Update tokens")
        message.typeKey(.return, modifierFlags: .command)
        waitForLabel(element("footer"), containing: "Committed to main.")
        XCTAssertEqual(row("design-tokens").label, "design-tokens, branch main, no local changes, 1 commit to push")

        // Nothing left to commit: the tab says so and offers the push.
        XCTAssertTrue(app.staticTexts["No local changes"].waitForExistence(timeout: 3))
        attach("no-changes-push-light")
        element("push-button").click()
        waitForLabel(element("footer"), containing: "Pushed 1 commit to origin/main.")
    }

    func testPullFromTheExpandedRepository() {
        launch()
        expand("web-frontend")
        XCTAssertTrue(element("pull-button").waitForExistence(timeout: 3))
        element("pull-button").click()
        waitForLabel(element("footer"), containing: "Pulled 3 commits into feat/login-redesign.")
        XCTAssertTrue(app.staticTexts["Tracking origin/feat/login-redesign"].exists)
    }

    func testDiscardConfirmsAndNamesTheFile() {
        launch()
        expand("track-api")
        let file = element("file-row-README.md")
        XCTAssertTrue(file.waitForExistence(timeout: 3))
        file.rightClick()
        XCTAssertTrue(app.menuItems["Copy Path"].waitForExistence(timeout: 3))
        app.menuItems["Discard Changes…"].click()

        XCTAssertTrue(app.staticTexts["Discard changes to “README.md”?"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Cancel"].exists)
        app.buttons["Discard Changes"].click()
        waitForLabel(element("footer"), containing: "Discarded changes to README.md.")
        XCTAssertFalse(file.exists)
        XCTAssertTrue(popover.exists, "the popover stays open behind the confirmation")
    }

    func testHistoryTabKeepsTheDraft() {
        launch()
        expand("track-api")
        let message = element("commit-message")
        XCTAssertTrue(message.waitForExistence(timeout: 3))
        message.click()
        message.typeText("Half-written")
        app.buttons["History"].click()
        XCTAssertFalse(message.exists)
        app.buttons["Changes, 4"].click()
        XCTAssertEqual(element("commit-message").value as? String, "Half-written")
        // Collapsing keeps it too.
        row("track-api").click()
        row("track-api").click()
        XCTAssertEqual(element("commit-message").value as? String, "Half-written")
    }

    func testHistoryHighlightsUnpushedCommitsLight() {
        history(appearance: "light")
    }

    func testHistoryHighlightsUnpushedCommitsDark() {
        history(appearance: "dark")
    }

    /// track-api is 2 commits ahead: both are highlighted above the origin/main marker, and
    /// pushing from the tab moves the marker to the top.
    private func history(appearance: String) {
        launch(appearance: appearance)
        expand("track-api")
        XCTAssertTrue(app.buttons["History"].waitForExistence(timeout: 3))
        app.buttons["History"].click()
        let list = element("commit-list")
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        waitForLabel(element("history-summary"), containing: "2 commits not pushed to origin/main")
        let rows = list.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'commit-row-'"))
        XCTAssertEqual(rows.count, 3)
        XCTAssertTrue(rows.element(boundBy: 0).label.hasPrefix("Local change 2, by Hoot Demo"))
        XCTAssertTrue(rows.element(boundBy: 0).label.hasSuffix("not pushed"))
        XCTAssertTrue(rows.element(boundBy: 2).label.hasPrefix("Initial commit"))
        XCTAssertFalse(rows.element(boundBy: 2).label.hasSuffix("not pushed"))
        let marker = element("upstream-marker")
        XCTAssertTrue(marker.exists)
        XCTAssertLessThan(rows.element(boundBy: 1).frame.minY, marker.frame.minY)
        XCTAssertLessThan(marker.frame.minY, rows.element(boundBy: 2).frame.minY)
        attach("history-\(appearance)")

        element("push-button").click()
        waitForLabel(element("footer"), containing: "Pushed 2 commits to origin/main.")
        waitForLabel(element("history-summary"), containing: "In sync with origin/main")
        XCTAssertFalse(rows.element(boundBy: 0).label.hasSuffix("not pushed"))
        XCTAssertLessThan(element("upstream-marker").frame.minY, rows.element(boundBy: 0).frame.minY)
        attach("history-pushed-\(appearance)")
    }

    /// web-frontend is 3 behind: the summary says so and Pull brings the commits into the list.
    func testHistoryShowsIncomingCommitsAndPullsThem() {
        launch()
        expand("web-frontend")
        app.buttons["History"].click()
        waitForLabel(element("history-summary"), containing: "3 incoming commits on origin/feat/login-redesign")
        XCTAssertTrue(element("pull-button").exists)
        waitForLabel(element("upstream-marker"), containing: "has 3 commits you don’t have yet")
        attach("history-behind")
        element("pull-button").click()
        waitForLabel(element("history-summary"), containing: "In sync with origin/feat/login-redesign")
        let top = element("commit-list").descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'commit-row-'")).element(boundBy: 0)
        waitForLabel(top, containing: "Teammate change 3")
    }

    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: popover.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
