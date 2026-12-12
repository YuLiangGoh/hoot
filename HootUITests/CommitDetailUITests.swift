import XCTest

/// Commit detail in the side panel (Phase 12). On the `mixed` demo, docs-site's History has a merge
/// of feature/search, "Document search", a commit by Ada Lovelace that renames the setup guide, and the
/// initial commit, all pushed to a remote that reads as GitHub.
@MainActor
final class CommitDetailUITests: XCTestCase {
    private var app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        app.terminate()
    }

    /// Launches on the demo, expands docs-site and shows its History.
    private func launch() {
        app.launchArguments = ["-HootDemo", "mixed", "-HootOpenPopoverOnLaunch"]
        app.launch()
        let docs = element("repo-row-docs-site")
        XCTAssertTrue(docs.waitForExistence(timeout: 20))
        waitForLabel(docs, "in sync")
        waitUntilStill(docs)
        tap(docs)
        XCTAssertTrue(app.buttons["History"].waitForExistence(timeout: 5))
        tap(app.buttons["History"])
        XCTAssertTrue(element("commit-list").waitForExistence(timeout: 5))
        waitUntilStill(commit("Initial commit"))
    }

    // MARK: - Helpers

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    /// A History row, by the start of what VoiceOver reads for it (its subject).
    private func commit(_ subject: String) -> XCUIElement {
        element("commit-list").descendants(matching: .any)
            .matching(NSPredicate(
                format: "identifier BEGINSWITH 'commit-row-' AND (label BEGINSWITH %@ OR value BEGINSWITH %@)", subject, subject
            ))
            .firstMatch
    }

    private var panel: XCUIElement {
        element("commit-panel")
    }

    private var subject: XCUIElement {
        element("commit-subject")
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

    /// Text in the side panel, by how it starts.
    private func text(beginningWith start: String) -> XCUIElement {
        panel.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@ OR value BEGINSWITH %@", start, start))
            .firstMatch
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

    // MARK: - Tests

    /// Clicking a commit: its message, author, committer, files, Copy and Open on GitHub; a file's diff
    /// and the way back; another commit swaps it; the same one again closes it.
    func testClickingThroughACommit() {
        launch()
        tap(commit("Rename the setup guide"))
        XCTAssertTrue(subject.waitForExistence(timeout: 5), "clicking a commit shows its detail")
        waitForLabel(subject, "Rename the setup guide to Getting started")
        waitForLabel(element("commit-body"), "It's the first page people open")
        XCTAssertTrue(text(beginningWith: "Ada Lovelace").exists)
        XCTAssertTrue(text(beginningWith: "Committed by Hoot Demo").exists)
        XCTAssertTrue(element("open-on-web").exists, "the remote is on GitHub")
        XCTAssertEqual(element("open-on-web").label, "Open on GitHub")
        XCTAssertTrue(element("revert-commit").isEnabled)
        let renamed = element("commit-file-docs/getting-started.md")
        XCTAssertTrue(renamed.exists)
        XCTAssertTrue(renamed.label.contains("from docs/setup.md"), renamed.label)
        XCTAssertTrue(element("commit-file-docs/index.md").exists)

        NSPasteboard.general.clearContents()
        tap(element("copy-commit-hash"))
        XCTAssertEqual(clipboard()?.count, 40, "the full hash")

        tap(renamed)
        XCTAssertTrue(element("diff-lines").waitForExistence(timeout: 5), "clicking a file shows its diff")
        XCTAssertFalse(subject.exists)
        tap(element("diff-back"))
        XCTAssertTrue(subject.waitForExistence(timeout: 3), "Back returns to the commit")

        tap(commit("Document search"))
        waitForLabel(subject, "Document search")
        XCTAssertTrue(element("commit-file-docs/search.md").waitForExistence(timeout: 3))
        tap(commit("Document search"))
        XCTAssertTrue(panel.waitForNonExistence(timeout: 3), "the same commit again closes it")
        XCTAssertTrue(element("search-field").exists, "and leaves the popover open")
    }

    /// A merge says what it joined, lists what it brought in, and doesn't offer Revert.
    func testMergeCommit() {
        launch()
        tap(commit("Merge branch"))
        XCTAssertTrue(subject.waitForExistence(timeout: 5))
        waitForLabel(text(beginningWith: "Merge of"), "feature/search")
        XCTAssertFalse(element("revert-commit").exists, "Revert isn't offered for a merge")
        XCTAssertTrue(element("commit-file-docs/search.md").exists, "the files it brought in")
    }

    /// The subjects of History's rows, in order.
    private func subjects() -> [String] {
        let rows = element("commit-list").descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'commit-row-'"))
        return (0 ..< rows.count).map { index in
            let row = rows.element(boundBy: index)
            let text = row.label.isEmpty ? (row.value as? String ?? "") : row.label
            return String(text.prefix { $0 != "," })
        }
    }

    /// The keyboard: Space opens, ↓ moves the detail along, Tab goes into the files, Return opens one,
    /// Esc goes back, then closes the panel, then leaves the commit.
    func testKeyboard() {
        launch()
        let order = subjects()
        XCTAssertEqual(order.count, 4, "\(order)")
        tap(commit(order[0]))
        XCTAssertTrue(subject.waitForExistence(timeout: 5))
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(panel.waitForNonExistence(timeout: 3), "Space on the open commit closes it")
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(subject.waitForExistence(timeout: 5), "Space opens the focused commit")
        waitForLabel(subject, order[1])
        app.typeKey(.downArrow, modifierFlags: [])
        waitForLabel(subject, order[2], timeout: 5)

        app.typeKey(.tab, modifierFlags: [])
        let first = panel.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'commit-file-'"))
            .firstMatch
        XCTAssertTrue(first.exists)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(element("diff-lines").waitForExistence(timeout: 5), "Tab into the files, Return opens the first")
        XCTAssertFalse(first.exists)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(first.waitForExistence(timeout: 3), "Esc goes back to the commit")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(panel.waitForNonExistence(timeout: 3), "then closes the panel")
        XCTAssertTrue(element("search-field").exists, "and the popover stays")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(element("repo-tabs").exists, "then focus goes to the repository, still expanded")
    }

    /// Revert…, confirmed: a new commit that undoes the chosen one, not pushed.
    func testRevert() {
        launch()
        tap(commit("Document search"))
        XCTAssertTrue(subject.waitForExistence(timeout: 5))
        tap(element("revert-commit"))
        let confirm = app.dialogs.buttons["Revert"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "Revert asks first")
        XCTAssertTrue(
            app.dialogs.staticTexts["Revert creates a new commit that undoes “Document search”. Nothing is pushed."]
                .exists
        )
        confirm.click()
        waitForLabel(element("footer"), "Reverted “Document search”. Nothing was pushed.")
        waitForLabel(element("history-summary"), "1 commit not pushed to origin/main")
        XCTAssertTrue(commit("Revert \"Document search\"").waitForExistence(timeout: 5))
        XCTAssertTrue(element("search-field").exists, "the popover stays open through the dialog")
    }
}
