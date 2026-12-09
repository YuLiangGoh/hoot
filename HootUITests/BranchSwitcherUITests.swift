import XCTest

/// Branch switcher (Phase 14): keyboard-only local switch, remote tracking switch, new branch
/// (invalid then valid), local-changes refusal, detached HEAD switch-back, and disabled during merge.
@MainActor
final class BranchSwitcherUITests: XCTestCase {
    private var app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        app.terminate()
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func hasFocus(_ element: XCUIElement) -> Bool {
        element.exists && (element.value(forKey: "hasKeyboardFocus") as? Bool == true)
    }

    private func tap(_ element: XCUIElement) {
        element.hover()
        element.click()
    }

    private func waitForLabel(_ element: XCUIElement, containing text: String, timeout: TimeInterval = 20) {
        let predicate = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)
        wait(for: [expectation(for: predicate, evaluatedWith: element)], timeout: timeout)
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

    private func waitForText(_ text: String, timeout: TimeInterval = 10) {
        let match = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)).firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: timeout), "expected text containing: \(text)")
    }

    func testKeyboardOnlyBranchSwitchingAndCreation() {
        app.launchArguments = ["-HootDemo", "mixed", "-HootOpenPopoverOnLaunch"]
        app.launch()
        let infra = element("repo-row-infra")
        XCTAssertTrue(infra.waitForExistence(timeout: 20))
        waitForLabel(infra, containing: "in sync")

        // Walk down to `infra` with ↓ and open the branch switcher with ⌘B.
        for _ in 0 ..< 15 where !hasFocus(infra) {
            app.typeKey(.downArrow, modifierFlags: [])
        }
        XCTAssertTrue(hasFocus(infra), "↓ reaches infra")
        app.typeKey("b", modifierFlags: .command)
        let branchSearch = element("branch-search-field")
        XCTAssertTrue(branchSearch.waitForExistence(timeout: 5))
        XCTAssertTrue(hasFocus(branchSearch), "branch search field takes focus on open")

        // Filter to a local branch, ↓ onto it, Return to switch.
        app.typeText("terraform")
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        waitForLabel(element("footer"), containing: "Switched to feat/terraform-v2.")
        waitForLabel(element("branch-button"), containing: "feat/terraform-v2")

        // Track a remote-only branch via keyboard.
        app.typeKey("b", modifierFlags: .command)
        XCTAssertTrue(branchSearch.waitForExistence(timeout: 5))
        app.typeText("upgrade")
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        waitForLabel(element("footer"), containing: "Switched to chore/upgrade-deps.")
        waitForLabel(element("branch-button"), containing: "chore/upgrade-deps")

        // Open New Branch… via ↓ + Return, reject an invalid name, then create a valid branch.
        app.typeKey("b", modifierFlags: .command)
        XCTAssertTrue(branchSearch.waitForExistence(timeout: 5))
        let newBranchButton = element("new-branch-button")
        for _ in 0 ..< 10 where !hasFocus(newBranchButton) {
            app.typeKey(.downArrow, modifierFlags: [])
        }
        XCTAssertTrue(hasFocus(newBranchButton))
        app.typeKey(.return, modifierFlags: [])
        let nameField = element("new-branch-field")
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        app.typeText("bad name")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(element("new-branch-error").waitForExistence(timeout: 5))

        app.typeKey("a", modifierFlags: .command)
        app.typeText("feat/from-keyboard")
        app.typeKey(.return, modifierFlags: [])
        waitForLabel(element("footer"), containing: "Switched to new branch feat/from-keyboard.")
        waitForLabel(element("branch-button"), containing: "feat/from-keyboard")
    }

    func testLocalChangesRefusalDetachedHeadAndMergeGuard() {
        // 1. Local changes block switching in `mixed` (`track-api`).
        app.launchArguments = ["-HootDemo", "mixed", "-HootOpenPopoverOnLaunch"]
        app.launch()
        let trackAPI = element("repo-row-track-api")
        XCTAssertTrue(trackAPI.waitForExistence(timeout: 20))
        waitForLabel(trackAPI, containing: "4 changed files")
        waitUntilStill(trackAPI)
        tap(trackAPI)
        let branchButton = element("branch-button")
        XCTAssertTrue(branchButton.waitForExistence(timeout: 5))
        tap(branchButton)
        let rateLimit = element("branch-row-feat/rate-limit")
        XCTAssertTrue(rateLimit.waitForExistence(timeout: 5))
        tap(rateLimit)
        let error = element("switch-error")
        XCTAssertTrue(error.waitForExistence(timeout: 5))
        waitForText("Couldn’t switch to feat/rate-limit")
        waitForText("would be overwritten by switching")
        XCTAssertLessThan(
            error.frame.maxY,
            element("repo-tabs").frame.minY + 4,
            "branch switch error appears right below the branch header, above the tabs"
        )
        tap(element("dismiss-switch-error"))
        XCTAssertTrue(error.waitForNonExistence(timeout: 3))
        app.terminate()

        // 2. Detached HEAD can switch back, and unfinished merge disables switching (`edge`).
        app.launchArguments = ["-HootDemo", "edge", "-HootOpenPopoverOnLaunch"]
        app.launch()
        let docs = element("repo-row-docs-site")
        XCTAssertTrue(docs.waitForExistence(timeout: 20))
        waitForLabel(docs, containing: "detached at")
        waitUntilStill(docs)
        tap(docs)
        let docsBranch = element("branch-button")
        XCTAssertTrue(docsBranch.waitForExistence(timeout: 5))
        waitForLabel(docsBranch, containing: "Detached at ")
        tap(docsBranch)
        let mainRow = element("branch-row-main")
        XCTAssertTrue(mainRow.waitForExistence(timeout: 5))
        tap(mainRow)
        waitForLabel(element("footer"), containing: "Switched to main.")

        tap(docs)
        let infra = element("repo-row-infra")
        XCTAssertTrue(infra.waitForExistence(timeout: 5))
        waitUntilStill(infra)
        tap(infra)
        let infraBranch = element("branch-button")
        XCTAssertTrue(infraBranch.waitForExistence(timeout: 5))
        XCTAssertFalse(infraBranch.isEnabled, "branch switcher is disabled during an unfinished merge")
    }
}
