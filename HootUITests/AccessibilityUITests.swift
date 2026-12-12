import XCTest

/// Xcode's accessibility audit (labels, roles, actions, hit regions, clipped text) over the popover,
/// an expanded repository's Changes and History, and every Settings pane, Light and Dark. Each
/// surface's screenshot and the issues found are kept in the test results.
///
/// Not counted, as the audit gets them wrong on macOS:
/// - "Action is missing" on pop-up buttons and menu buttons. The native `Picker` gets it too;
///   both open with the keyboard and VoiceOver.
/// - The native slider's thumb, which has no name of its own (the slider has).
/// - Elements with no frame: the previous Settings pane, still fading out.
/// - Contrast. It samples the screen and misreads the translucent panel: it flags primary text
///   at over 10:1. `ContrastTests.testTextIsReadableOnTheGlass` checks every text colour over the
///   glass instead, against the worst backdrops measured.
@MainActor
final class AccessibilityUITests: XCTestCase {
    private var app = XCUIApplication()
    private var issues: [String] = []

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        app.terminate()
    }

    func testAuditLight() throws {
        try audit(appearance: "light")
    }

    func testAuditDark() throws {
        try audit(appearance: "dark")
    }

    private func audit(appearance: String) throws {
        app.launchArguments = [
            "-HootDemo", "mixed", "-HootOpenPopoverOnLaunch", "-appearance", appearance,
            "-HootDefaultsSuite", "io.github.yulianggoh.hoot.uitests.a11y", "-HootDemoCommitMessages", "ready",
        ]
        app.launch()
        let trackAPI = element("repo-row-track-api")
        XCTAssertTrue(trackAPI.waitForExistence(timeout: 20))
        waitForLabel(trackAPI, containing: "4 changed files")
        waitForLabel(element("repo-row-infra"), containing: "in sync")

        try check("popover")

        tap(trackAPI)
        XCTAssertTrue(element("commit-message").waitForExistence(timeout: 5))
        try check("changes")

        // A suggested message, with Suggest Message back in the field (Phase 23).
        tap(element("suggest-message"))
        waitForLabel(element("commit-message"), containing: "Update")
        try check("suggested message")

        // The branch switcher inside the expanded repository (Phase 14).
        tap(element("branch-button"))
        XCTAssertTrue(element("branch-switcher").waitForExistence(timeout: 5))
        try check("branch switcher")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(element("commit-message").waitForExistence(timeout: 5))

        // The diff in the side panel (Phase 11).
        tap(element("file-row-README.md"))
        XCTAssertTrue(element("diff-lines").waitForExistence(timeout: 5))
        try check("diff")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(element("diff-panel").waitForNonExistence(timeout: 3))

        tap(app.buttons["History"])
        XCTAssertTrue(element("history-summary").waitForExistence(timeout: 5))
        try check("history")

        // A commit's detail in the side panel, then one of its files (Phase 12).
        let commit = element("commit-list").descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'commit-row-'")).firstMatch
        tap(commit)
        XCTAssertTrue(element("commit-subject").waitForExistence(timeout: 5))
        try check("commit")
        let file = element("commit-panel").descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'commit-file-'")).firstMatch
        tap(file)
        XCTAssertTrue(element("diff-back").waitForExistence(timeout: 5))
        try check("commit file")
        tap(element("diff-back"))
        XCTAssertTrue(element("close-commit").waitForExistence(timeout: 3))
        tap(element("close-commit"))
        XCTAssertTrue(element("commit-panel").waitForNonExistence(timeout: 3))

        // Collapse track-api so web-frontend sits cleanly in view, then audit incoming commits.
        tap(trackAPI)
        let webFrontend = element("repo-row-web-frontend")
        XCTAssertTrue(webFrontend.waitForExistence(timeout: 5))
        waitForLabel(webFrontend, containing: "3 commits to pull")
        tap(webFrontend)
        let incomingDisclosure = element("incoming-disclosure")
        XCTAssertTrue(incomingDisclosure.waitForExistence(timeout: 5))
        tap(incomingDisclosure)
        XCTAssertTrue(element("incoming-commit-list").waitForExistence(timeout: 5))
        try check("incoming changes")
        tap(app.buttons["History"])
        XCTAssertTrue(element("history-incoming").waitForExistence(timeout: 5))
        try check("incoming history")

        // Stashes in Changes and stash diff in the side panel (Phase 15).
        tap(webFrontend)
        let infra = element("repo-row-infra")
        XCTAssertTrue(infra.waitForExistence(timeout: 5))
        tap(infra)
        let stashDisclosure = element("stash-disclosure")
        XCTAssertTrue(stashDisclosure.waitForExistence(timeout: 5))
        tap(stashDisclosure)
        XCTAssertTrue(element("stash-list").waitForExistence(timeout: 5))
        try check("stashes")
        tap(element("stash-row-stash@{0}"))
        XCTAssertTrue(element("stash-diff-content").waitForExistence(timeout: 5))
        try check("stash diff")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(element("stash-panel").waitForNonExistence(timeout: 3))

        let gear = element("settings-button")
        gear.click()
        let window = app.windows["settings-window"]
        XCTAssertTrue(window.waitForExistence(timeout: 3))
        for pane in ["General", "Appearance", "Repositories", "Git & Refresh", "Commit Messages"] {
            window.toolbars.buttons[pane].click()
            // The old pane fades out first.
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.6))
            try check("settings \(pane)")
        }

        let report = issues.joined(separator: "\n")
        add(XCTAttachment(string: report))
        XCTAssertTrue(issues.isEmpty, "\(issues.count) accessibility issues:\n\(report)")
    }

    private func check(_ surface: String) throws {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = surface
        shot.lifetime = .keepAlways
        add(shot)
        try app.performAccessibilityAudit { [self] issue in
            guard !Self.isKnownFalsePositive(issue) else { return true }
            let element = issue.element
            let value = element?.value as? String
            let who = [element?.identifier, element?.label, value, element.map { "\($0.elementType.rawValue)" }]
                .compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " | ")
            issues
                .append(
                    "[\(surface)] \(issue.auditType.rawValue) \(issue.compactDescription) — \(who) @ \(element?.frame ?? .zero)"
                )
            return true
        }
    }

    private static func isKnownFalsePositive(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        guard let element = issue.element, element.frame != .zero else { return true }
        switch (issue.auditType, element.elementType) {
        case (.action, .popUpButton), (.action, .menuButton), (.sufficientElementDescription, .valueIndicator),
             (.sufficientElementDescription, .helpTag):
            return true
        case (.contrast, _):
            return true
        default:
            return false
        }
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func tap(_ element: XCUIElement) {
        var frame = element.frame
        var stillFor = 0
        for _ in 0 ..< 40 where stillFor < 3 {
            Thread.sleep(forTimeInterval: 0.1)
            let now = element.frame
            stillFor = now == frame ? stillFor + 1 : 0
            frame = now
        }
        element.hover()
        element.click()
    }

    private func waitForLabel(_ element: XCUIElement, containing value: String, timeout: TimeInterval = 20) {
        let predicate = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", value, value)
        wait(for: [expectation(for: predicate, evaluatedWith: element)], timeout: timeout)
    }
}
