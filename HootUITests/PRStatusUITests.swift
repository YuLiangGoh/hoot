import XCTest

/// Pull request status (Phase 20) against the demo forge (`-HootDemoPullRequests`): the collapsed
/// row's failing-checks note, the expanded badge, an unavailable status, and Open / Create Pull
/// Request in the menus. Nothing here talks to GitHub or GitLab.
@MainActor
final class PRStatusUITests: XCTestCase {
    private var app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        app.terminate()
    }

    private func launch(appearance: String) {
        app.launchArguments = [
            "-HootDemo", "mixed", "-HootDemoPullRequests", "-HootOpenPopoverOnLaunch", "-appearance", appearance,
            "-HootDefaultsSuite", "PRStatusUITests",
        ]
        app.launch()
    }

    private func row(_ name: String) -> XCUIElement {
        app.descendants(matching: .any)["repo-row-\(name)"].firstMatch
    }

    private var badge: XCUIElement {
        app.descendants(matching: .any)["pull-request-badge"].firstMatch
    }

    private func waitForLabel(_ element: XCUIElement, containing value: String, timeout: TimeInterval = 20) {
        let predicate = NSPredicate(format: "label CONTAINS %@", value)
        wait(for: [expectation(for: predicate, evaluatedWith: element)], timeout: timeout)
    }

    /// Clicks once the list has stopped reordering: rows move while the first snapshots arrive.
    private func whenSettled(_ element: XCUIElement, _ action: (XCUIElement) -> Void) {
        var frame = element.frame
        var stillFor = 0
        for _ in 0 ..< 50 where stillFor < 10 {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
            let now = element.frame
            stillFor = now == frame ? stillFor + 1 : 0
            frame = now
        }
        element.hover()
        action(element)
    }

    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.dialogs["hoot-popover"].screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testBadgesAndMenusLight() {
        check(appearance: "light")
    }

    func testBadgesAndMenusDark() {
        check(appearance: "dark")
    }

    private func check(appearance: String) {
        launch(appearance: appearance)
        XCTAssertTrue(row("web-frontend").waitForExistence(timeout: 20))
        // Collapsed, only failing checks show, and the row says so.
        waitForLabel(row("web-frontend"), containing: "checks failing on pull request 128")
        XCTAssertFalse(row("design-tokens").label.contains("pull request"), "passing checks stay out of the list")
        screenshot("Collapsed (\(appearance))")

        // Expanded, the badge says it in words.
        whenSettled(row("web-frontend")) { $0.click() }
        XCTAssertTrue(badge.waitForExistence(timeout: 10))
        waitForLabel(badge, containing: "Pull request 128, Redesign the login page, checks failing, changes requested")
        screenshot("Expanded web-frontend (\(appearance))")
        app.typeKey(.escape, modifierFlags: [])

        // A failure shows as unavailable, its reason in the tooltip and spoken label.
        whenSettled(row("infra")) { $0.click() }
        XCTAssertTrue(badge.waitForExistence(timeout: 10))
        waitForLabel(badge, containing: "Merge request status unavailable. GitLab rejected the token")
        screenshot("Unavailable (\(appearance))")
        app.typeKey(.escape, modifierFlags: [])

        // Menus: Open for a pull request, Create… for a pushed branch with none.
        whenSettled(row("design-tokens")) { $0.rightClick() }
        XCTAssertTrue(app.menuItems["Open Pull Request"].waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        whenSettled(row("data-pipeline")) { $0.rightClick() }
        XCTAssertTrue(app.menuItems["Create Pull Request…"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.menuItems["Open Pull Request"].exists)
        app.typeKey(.escape, modifierFlags: [])
        whenSettled(row("billing-service")) { $0.rightClick() }
        XCTAssertTrue(app.menuItems["Fetch"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.menuItems["Create Pull Request…"].exists, "the default branch takes pull requests")
        app.typeKey(.escape, modifierFlags: [])
    }

    func testAccessibilityAuditWithBadge() throws {
        launch(appearance: "light")
        XCTAssertTrue(row("web-frontend").waitForExistence(timeout: 20))
        waitForLabel(row("web-frontend"), containing: "checks failing")
        whenSettled(row("web-frontend")) { $0.click() }
        XCTAssertTrue(badge.waitForExistence(timeout: 10))
        var issues: [String] = []
        try app.performAccessibilityAudit { issue in
            // As in AccessibilityUITests: contrast is checked on the tokens (TokenTests), and macOS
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
        XCTAssertEqual(issues, [])
    }
}
