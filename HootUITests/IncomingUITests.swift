import XCTest

/// Incoming commits in Changes and History (Phase 13), tested against the `mixed` demo:
/// - `web-frontend` is 3 commits behind `origin/main`
/// - `mobile-app` is 1 ahead and 2 behind (`pull.rebase` unset)
@MainActor
final class IncomingUITests: XCTestCase {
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
        let row = element("repo-row-web-frontend")
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        waitForLabel(row, "3 commits to pull")
        waitUntilStill(row)
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func tap(_ element: XCUIElement) {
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

    private func incomingRowInChanges(_ subject: String) -> XCUIElement {
        element("incoming-commit-list").descendants(matching: .any)
            .matching(NSPredicate(
                format: "identifier BEGINSWITH 'incoming-commit-row-' AND (label BEGINSWITH %@ OR value BEGINSWITH %@)",
                subject, subject
            ))
            .firstMatch
    }

    private func commitRowInHistory(_ subject: String) -> XCUIElement {
        element("history-incoming").descendants(matching: .any)
            .matching(NSPredicate(
                format: "identifier BEGINSWITH 'commit-row-' AND (label BEGINSWITH %@ OR value BEGINSWITH %@)",
                subject, subject
            ))
            .firstMatch
    }

    func testChangesDisclosureHistoryAndPullClearIncoming() {
        launch()

        // Folded by default in Changes, unfolds on click, opens commit detail, then clears on Pull.
        tap(element("repo-row-web-frontend"))
        let disclosure = element("incoming-disclosure")
        XCTAssertTrue(disclosure.waitForExistence(timeout: 5))
        XCTAssertFalse(element("incoming-commit-list").exists, "folded by default")

        tap(disclosure)
        XCTAssertTrue(element("incoming-commit-list").waitForExistence(timeout: 5))
        let second = incomingRowInChanges("Teammate change 2")
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        tap(second)
        XCTAssertTrue(element("commit-subject").waitForExistence(timeout: 5))
        XCTAssertTrue(
            (element("commit-subject").value as? String ?? element("commit-subject").label)
                .contains("Teammate change 2")
        )

        // History shows incoming commits above the upstream marker and opens detail.
        tap(app.buttons["History"])
        XCTAssertTrue(element("history-incoming").waitForExistence(timeout: 5))
        XCTAssertTrue(element("upstream-marker").waitForExistence(timeout: 5))
        XCTAssertLessThan(
            element("history-incoming").frame.maxY,
            element("upstream-marker").frame.minY + 4,
            "incoming block sits above the upstream marker"
        )
        let third = commitRowInHistory("Teammate change 3")
        XCTAssertTrue(third.waitForExistence(timeout: 5))
        tap(third)
        XCTAssertTrue(element("commit-subject").waitForExistence(timeout: 5))
        XCTAssertTrue(
            (element("commit-subject").value as? String ?? element("commit-subject").label)
                .contains("Teammate change 3")
        )

        // Pulling removes the incoming block and moves the pulled commit into the regular list.
        tap(element("pull-button"))
        XCTAssertTrue(element("history-incoming").waitForNonExistence(timeout: 10))
        XCTAssertTrue(element("commit-subject").exists)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(element("commit-panel").waitForNonExistence(timeout: 5))
    }

    func testDivergedRepositoryShowsPullRebaseNote() {
        launch()
        let mobile = element("repo-row-mobile-app")
        XCTAssertTrue(mobile.waitForExistence(timeout: 10))
        waitUntilStill(mobile)
        tap(mobile)
        let disclosure = element("incoming-disclosure")
        XCTAssertTrue(disclosure.waitForExistence(timeout: 5))
        waitForLabel(disclosure, "Set pull.rebase")
    }
}
