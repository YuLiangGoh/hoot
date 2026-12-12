import XCTest

/// Side-by-side diffs (Phase 21) on the `mixed` demo: switching a file's diff in the side panel, the
/// panel widening for two columns, selecting and copying in the new file's column, ⇧⌘D back to inline,
/// and the same switch in the graph window. Settings are kept in a defaults suite of their own.
@MainActor
final class DiffLayoutUITests: XCTestCase {
    private var app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        app.terminate()
    }

    private func launch(appearance: String) {
        app.launchArguments = [
            "-HootDemo", "mixed", "-HootOpenPopoverOnLaunch", "-appearance", appearance,
            "-HootDefaultsSuite", "io.github.yulianggoh.hoot.uitests.diff-layout.\(UUID().uuidString)",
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

    /// A row of the open diff, found by what VoiceOver reads for it.
    private func line(_ label: String, in lines: XCUIElement) -> XCUIElement {
        lines.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR value == %@", label, label)).firstMatch
    }

    private func clipboard() -> String? {
        for _ in 0 ..< 20 {
            if let text = NSPasteboard.general.string(forType: .string) {
                return text
            }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        }
        return nil
    }

    private func waitForWidth(_ element: XCUIElement, atLeast width: CGFloat? = nil, below: CGFloat? = nil) {
        let predicate = NSPredicate { object, _ in
            guard let frame = (object as? XCUIElement)?.frame else { return false }
            return (width.map { frame.width >= $0 } ?? true) && (below.map { frame.width < $0 } ?? true)
        }
        wait(for: [expectation(for: predicate, evaluatedWith: element)], timeout: 5)
    }

    private func attach(_ element: XCUIElement, _ name: String) {
        let attachment = XCTAttachment(screenshot: element.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testSidePanelLight() {
        runSidePanel(appearance: "Light")
    }

    func testSidePanelDark() {
        runSidePanel(appearance: "Dark")
    }

    /// README in track-api: line 1 changed, line 2 added.
    private func runSidePanel(appearance: String) {
        launch(appearance: appearance)
        let trackAPI = element("repo-row-track-api")
        XCTAssertTrue(trackAPI.waitForExistence(timeout: 20))
        waitForLabel(trackAPI, "4 changed files")
        tap(trackAPI)
        tap(element("file-row-README.md"))
        let panel = element("diff-panel")
        let lines = element("diff-lines")
        XCTAssertTrue(lines.waitForExistence(timeout: 5))
        let inlineWidth = panel.frame.width
        XCTAssertTrue(line("Removed, line 1: # track-api", in: lines).waitForExistence(timeout: 5), "inline first")

        // Side by side: the panel widens, and a row reads both sides.
        tap(element("diff-layout"))
        let changed = line("Removed, line 1: # track-api; Added, line 1: edited 0", in: lines)
        XCTAssertTrue(changed.waitForExistence(timeout: 5), "the changed line faces its new version")
        XCTAssertTrue(line("Added, line 2: more", in: lines).exists, "an added line with a blank facing it")
        waitForWidth(panel, atLeast: inlineWidth + 200)
        XCTAssertEqual(element("diff-layout").label, "Show Inline")
        attach(panel, "side-by-side-\(appearance)")

        // A click in the right half selects the new line; ⌘C copies the new file's text.
        let right = changed.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5))
        right.hover()
        right.click()
        let selected = expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: changed)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 3), .completed, "a click selects the line")
        NSPasteboard.general.clearContents()
        app.typeKey("c", modifierFlags: .command)
        XCTAssertEqual(clipboard(), "edited 0", "copies the new file's side")
        // ⇧↓ extends within the same column.
        app.typeKey(.downArrow, modifierFlags: .shift)
        NSPasteboard.general.clearContents()
        app.typeKey("c", modifierFlags: .command)
        XCTAssertEqual(clipboard(), "edited 0\nmore")

        // ⇧⌘D: back to inline, the panel at its usual width.
        app.typeKey("d", modifierFlags: [.command, .shift])
        XCTAssertTrue(line("Removed, line 1: # track-api", in: lines).waitForExistence(timeout: 5))
        waitForWidth(panel, below: inlineWidth + 1)
        XCTAssertEqual(element("diff-layout").label, "Show Side by Side")
    }

    /// The graph window's commit files switch too, and the detail pane grows for two columns.
    func testGraphWindow() {
        launch(appearance: "Light")
        let row = element("repo-row-docs-site")
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        tap(row)
        tap(app.buttons["History"])
        tap(element("open-full-graph"))
        XCTAssertTrue(element("graph-commit-detail").waitForExistence(timeout: 10))
        let file = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'commit-file-'"))
            .firstMatch
        tap(file)
        let lines = element("graph-diff-lines")
        XCTAssertTrue(lines.waitForExistence(timeout: 10))
        tap(element("diff-layout"))
        let sideBySide = lines.descendants(matching: .any).matching(NSPredicate(format: "label == 'Changed lines, side by side'"))
            .firstMatch
        let narrow = element("diff-too-narrow")
        let either = NSPredicate { _, _ in sideBySide.exists || narrow.exists }
        wait(for: [expectation(for: either, evaluatedWith: nil)], timeout: 5)
        attach(app.windows.firstMatch, "graph-side-by-side")
        XCTAssertTrue(sideBySide.exists, "the detail pane widens enough for two columns")
        app.typeKey("d", modifierFlags: [.command, .shift])
        XCTAssertTrue(sideBySide.waitForNonExistence(timeout: 5), "⇧⌘D back to inline")
    }

    func testAccessibilityAudit() throws {
        launch(appearance: "Light")
        let trackAPI = element("repo-row-track-api")
        XCTAssertTrue(trackAPI.waitForExistence(timeout: 20))
        waitForLabel(trackAPI, "4 changed files")
        tap(trackAPI)
        tap(element("file-row-README.md"))
        tap(element("diff-layout"))
        XCTAssertTrue(element("diff-lines").waitForExistence(timeout: 5))
        var issues: [String] = []
        try app.performAccessibilityAudit { issue in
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
        XCTAssertEqual(issues, [])
    }
}
