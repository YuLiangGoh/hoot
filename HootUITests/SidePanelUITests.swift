import XCTest

/// The diff in the side panel beside the popover (Phase 11). Clicking a file, or Space on it, shows its
/// diff; focus moves between the two panels without closing either, and everything that closes the
/// popover closes both. On the `mixed` demo, where track-api has four changed files.
@MainActor
final class SidePanelUITests: XCTestCase {
    private var app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
    }

    /// Launches on the demo and expands track-api, whose files are then in view.
    private func launch() {
        // Settings of its own: a diff layout saved as side by side would change the lines' labels.
        app.launchArguments = [
            "-HootDemo", "mixed", "-HootOpenPopoverOnLaunch",
            "-HootDefaultsSuite", "io.github.yulianggoh.hoot.uitests.side-panel.\(UUID().uuidString)",
        ]
        app.launch()
        XCTAssertTrue(search.waitForExistence(timeout: 20))
        let trackAPI = element("repo-row-track-api")
        XCTAssertTrue(trackAPI.waitForExistence(timeout: 20))
        waitForLabel(trackAPI, "4 changed files")
        waitUntilStill(trackAPI)
        tap(trackAPI)
        XCTAssertTrue(readme.waitForExistence(timeout: 5))
        waitUntilStill(readme)
    }

    override func tearDown() {
        app.terminate()
    }

    // MARK: - Helpers

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private var search: XCUIElement {
        element("search-field")
    }

    private var readme: XCUIElement {
        element("file-row-README.md")
    }

    private var diffPanel: XCUIElement {
        element("diff-panel")
    }

    private var diffLines: XCUIElement {
        element("diff-lines")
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

    /// A line of the open diff, found by what VoiceOver reads for it.
    private func line(_ label: String) -> XCUIElement {
        diffLines.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR value == %@", label, label)).firstMatch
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

    private func waitForSelected(_ element: XCUIElement, _ message: String) {
        let selected = expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: element)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 3), .completed, message)
    }

    private func openReadme() {
        tap(readme)
        XCTAssertTrue(diffLines.waitForExistence(timeout: 5), "clicking a file shows its diff")
    }

    private func assertBothClosed(_ message: String) {
        XCTAssertTrue(search.waitForNonExistence(timeout: 3), "popover: \(message)")
        XCTAssertFalse(diffPanel.exists, "side panel: \(message)")
    }

    // MARK: - Tests

    //
    // Each launch costs about 15 seconds, so steps that leave the app as the next one needs share one.
    // Those that close the popover come last in their test.

    /// Clicking: beside the popover, swapping files, the same file closing it, the checkbox not
    /// opening it; then the keyboard: Space opens, ↓ moves the diff along, Space closes.
    func testOpeningSwappingAndClosing() {
        launch()
        let checkbox = readme.checkBoxes.firstMatch
        tap(checkbox)
        XCTAssertFalse(diffPanel.waitForExistence(timeout: 1), "the checkbox only includes or leaves out the file")
        tap(checkbox)

        openReadme()
        XCTAssertTrue(line("Removed, line 1: # track-api").exists)
        XCTAssertTrue(line("Added, line 1: edited 0").exists)
        XCTAssertTrue(line("Added, line 2: more").exists)
        XCTAssertTrue(readme.isSelected, "the file's row shows it's the one in the panel")
        let popover = element("hoot-popover")
        let side = element("hoot-side-panel")
        XCTAssertLessThan(side.frame.maxX, popover.frame.minX, "on the left of a popover at the right of the menu bar")
        XCTAssertEqual(side.frame.minY, popover.frame.minY, accuracy: 1, "top edges level")
        XCTAssertEqual(popover.frame.minX - side.frame.maxX, 8, accuracy: 1, "8 points apart")

        tap(element("file-row-src/app.ts"))
        XCTAssertTrue(line("Added, line 1: edited 2").waitForExistence(timeout: 3), "another file swaps the diff")
        XCTAssertFalse(line("Removed, line 1: # track-api").exists)
        tap(element("file-row-src/app.ts"))
        XCTAssertTrue(diffPanel.waitForNonExistence(timeout: 3), "clicking the file again closes it")
        XCTAssertTrue(search.exists, "and leaves the popover open")

        // Keyboard: back to the repository's row, ↓ to its first file.
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(element("commit-message").exists, "Esc from a file goes to its row, the repository stays open")
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(line("Removed, line 1: # track-api").waitForExistence(timeout: 5), "Space shows README's diff")
        app.typeKey(.downArrow, modifierFlags: [])
        XCTAssertTrue(line("Removed, line 1: # track-api").waitForNonExistence(timeout: 3), "↓ moves the diff along")
        XCTAssertTrue(
            line("Added, line 4: import { NotFound } from \"../errors\"").waitForExistence(timeout: 3),
            "to src/routes/user.ts"
        )
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(diffPanel.waitForNonExistence(timeout: 3), "Space again closes it")
    }

    /// Focus moving between the panels closes neither; Esc from either, Close and collapsing close
    /// only the side panel; so does the file no longer being changed.
    func testFocusAndClosing() {
        launch()
        openReadme()
        tap(line("Added, line 2: more"))
        XCTAssertTrue(diffPanel.exists && search.exists, "after a click in the diff")
        let message = element("commit-message")
        tap(message)
        message.typeText("Edit")
        XCTAssertTrue(diffPanel.exists && search.exists, "after clicking back into the popover and typing")

        // Esc closes the side panel before anything else, even from the commit message.
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(diffPanel.waitForNonExistence(timeout: 3), "Esc in the popover closes the side panel first")
        XCTAssertTrue(message.exists, "and leaves the repository expanded")

        openReadme()
        tap(line("Added, line 2: more"))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(diffPanel.waitForNonExistence(timeout: 3), "Esc in the side panel closes it")
        XCTAssertTrue(search.exists, "and leaves the popover open")
        XCTAssertFalse(readme.isSelected)

        openReadme()
        tap(diffPanel.buttons["Close Diff"])
        XCTAssertTrue(diffPanel.waitForNonExistence(timeout: 3), "Close")
        XCTAssertTrue(search.exists)

        // The diff follows the repository's status: once README is discarded it has nothing to show.
        // (Reloading as the file changes on disk is in DiffPanelTests: this runner can't write there.)
        openReadme()
        readme.hover()
        readme.rightClick()
        tap(app.menuItems["Discard Changes…"])
        tap(app.buttons["Discard Changes"])
        XCTAssertTrue(diffPanel.waitForNonExistence(timeout: 10), "a file that's no longer changed closes its diff")

        tap(element("file-row-src/app.ts"))
        XCTAssertTrue(diffLines.waitForExistence(timeout: 5))
        tap(element("repo-row-track-api"))
        XCTAssertTrue(diffPanel.waitForNonExistence(timeout: 3), "collapsing the repository closes the diff")
    }

    /// Whole lines: click and ⇧-click, ⌘C; then from the keyboard: Tab from the file into its lines,
    /// ⇧↓, ⌘C, and ⇧Tab back to the file, where ↓ still moves the diff along.
    func testSelectingAndCopyingLines() {
        launch()
        openReadme()
        let expected = "# track-api\nedited 0\nmore"
        let first = line("Removed, line 1: # track-api")
        let last = line("Added, line 2: more")
        tap(first)
        waitForSelected(first, "a click selects the line")
        last.hover()
        XCUIElement.perform(withKeyModifiers: .shift) { last.click() }
        waitForSelected(last, "⇧-click extends the selection")
        XCTAssertTrue(first.isSelected && line("Added, line 1: edited 0").isSelected, "to every line between")
        NSPasteboard.general.clearContents()
        app.typeKey("c", modifierFlags: .command)
        XCTAssertEqual(clipboard(), expected, "⌘C copies the code of the lines, without numbers or markers")

        // Esc closes the side panel, back to README in the popover.
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(diffPanel.waitForNonExistence(timeout: 3))
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(first.waitForExistence(timeout: 5), "Space shows README's diff again")
        XCTAssertFalse(first.isSelected, "with nothing selected")
        app.typeKey(.tab, modifierFlags: [])
        waitForSelected(first, "Tab goes into the lines and selects the first")
        app.typeKey(.downArrow, modifierFlags: .shift)
        app.typeKey(.downArrow, modifierFlags: .shift)
        waitForSelected(last, "⇧↓ extends the selection")
        NSPasteboard.general.clearContents()
        app.typeKey("c", modifierFlags: .command)
        XCTAssertEqual(clipboard(), expected)

        app.typeKey(.tab, modifierFlags: .shift)
        app.typeKey(.downArrow, modifierFlags: [])
        XCTAssertTrue(first.waitForNonExistence(timeout: 3), "after ⇧Tab, ↓ moves through the files again")
        XCTAssertTrue(diffPanel.exists && search.exists, "neither closed")
    }

    func testAnotherAppTakingFocusClosesBoth() {
        launch()
        openReadme()
        tap(line("Added, line 2: more"))
        XCUIApplication(bundleIdentifier: "com.apple.finder").activate()
        assertBothClosed("another app came forward while the side panel had focus")
    }

    func testHotKeyClosesBoth() {
        launch()
        openReadme()
        tap(line("Added, line 2: more"))
        app.typeKey("g", modifierFlags: [.command, .option])
        assertBothClosed("⌥⌘G with the side panel focused")
        app.typeKey("g", modifierFlags: [.command, .option])
        XCTAssertTrue(search.waitForExistence(timeout: 3), "⌥⌘G opens the popover again")
        XCTAssertFalse(diffPanel.exists, "without the diff")
    }

    func testOwlClosesBoth() throws {
        launch()
        let statusItem = app.statusItems.firstMatch
        try XCTSkipUnless(statusItem.waitForExistence(timeout: 3), "Menu bar icon is hidden on this display")
        openReadme()
        tap(line("Added, line 2: more"))
        statusItem.click()
        assertBothClosed("clicking the owl with the side panel focused")
    }
}
