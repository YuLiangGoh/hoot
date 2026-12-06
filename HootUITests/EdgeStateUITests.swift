import XCTest

/// Spec 11's 17 empty and edge states, Light and Dark, against real fixture repositories, plus Git's own
/// edge cases (unfinished merge, detached HEAD, renamed branch, submodule). Each state is checked and
/// kept as a screenshot named after its number in spec 11.
@MainActor
final class EdgeStateUITests: XCTestCase {
    private var app = XCUIApplication()
    private var appearance = "light"

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        app.terminate()
    }

    func testEdgeStatesLight() throws {
        try walkThroughEdgeStates("light")
    }

    func testEdgeStatesDark() throws {
        try walkThroughEdgeStates("dark")
    }

    private func walkThroughEdgeStates(_ appearance: String) throws {
        self.appearance = appearance
        try emptyStates()
        overviewStates()
        changeStates()
        problemStates()
        gitEdgeCases()
    }

    // MARK: - States

    /// 1 and 2: no repositories, and a scan that finds none.
    private func emptyStates() throws {
        launch("empty")
        XCTAssertTrue(app.staticTexts["No repositories yet"].waitForExistence(timeout: 20))
        attach("01-first-launch")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("hoot-nothing-here-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("notes"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        tap(app.buttons["Scan Folder…"])
        let picker = app.sheets.firstMatch.exists ? app.sheets.firstMatch : app.dialogs["Scan Folder"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText(folder.path + "\n")
        XCTAssertTrue(picker.buttons["Scan"].waitForExistence(timeout: 3))
        tap(picker.buttons["Scan"])
        waitForLabel(element("footer"), containing: "No Git repositories found in \(folder.lastPathComponent).")
        attach("02-scan-finds-nothing")
        app.terminate()
    }

    /// 3, 4, 6 to 10: the Overview's states.
    private func overviewStates() {
        launch("clean")
        XCTAssertTrue(row("track-api").waitForExistence(timeout: 20))
        waitForLabel(row("infra"), containing: "in sync")
        attach("03-all-clean-and-synced")
        app.terminate()

        launch("mixed")
        XCTAssertTrue(row("track-api").waitForExistence(timeout: 20))
        waitForLabel(row("data-pipeline"), containing: "Couldn’t fetch")
        XCTAssertTrue(row("design-tokens").label.contains("7 changed files"))
        XCTAssertTrue(row("billing-service").label.contains("3 commits to push"), "6: ahead")
        XCTAssertTrue(row("web-frontend").label.contains("3 commits to pull"), "7: behind")
        XCTAssertTrue(row("mobile-app").label.contains("1 commit to push, 2 commits to pull"), "8: both")
        XCTAssertTrue(row("old-prototype").label.contains("folder not found"), "9: unavailable")
        attach("06-09-ahead-behind-both-unavailable")

        expand("design-tokens")
        XCTAssertTrue(app.staticTexts["7 files"].waitForExistence(timeout: 3))
        attach("04-only-modified-files")
        tap(row("design-tokens"))

        tap(element("search-field"))
        element("search-field").typeText("zzz")
        XCTAssertTrue(app.staticTexts["No repositories match “zzz”"].waitForExistence(timeout: 3))
        attach("10-search-no-results")
        app.terminate()
    }

    /// 5, 11 to 13: what's in a repository, and why Commit is unavailable.
    private func changeStates() {
        launch("edge")
        XCTAssertTrue(row("web-frontend").waitForExistence(timeout: 30))
        waitForLabel(row("billing-service"), containing: "Couldn’t fetch")
        attach("edge-overview")

        expand("web-frontend")
        for (path, status) in [
            ("src/added.ts", "Added"), ("docs/setup.md", "Deleted"), ("src/new-name.ts", "Renamed"),
            ("src/app.ts", "Modified"), ("notes.txt", "Untracked"),
        ] {
            let file = element("file-row-\(path)")
            XCTAssertTrue(file.waitForExistence(timeout: 3), path)
            XCTAssertTrue(file.label.hasPrefix(status), "\(path): \(file.label)")
        }
        attach("05-added-deleted-renamed-untracked")
        XCTAssertFalse(element("commit-push-button").isEnabled)
        XCTAssertFalse(element("commit-button").isEnabled)
        attach("12-commit-message-missing")

        tap(element("commit-message"))
        element("commit-message").typeText("Rename the old module")
        XCTAssertTrue(element("commit-push-button").isEnabled)
        tap(app.checkBoxes["Include all files in commit"])
        XCTAssertTrue(app.staticTexts["0 of 5 files selected"].waitForExistence(timeout: 3))
        XCTAssertFalse(element("commit-push-button").isEnabled)
        attach("13-no-files-selected")
        tap(row("web-frontend"))

        expand("new-service")
        tap(app.buttons["History"])
        waitForLabel(element("history-empty"), containing: "No commits yet")
        attach("11-no-commits")
        tap(app.buttons["Changes, 1"])
        tap(row("new-service"))
    }

    /// 14 to 16: an operation running, an authentication failure, and a pull that conflicts.
    private func problemStates() {
        expand("data-pipeline")
        tap(element("repo-actions-menu"))
        tap(app.menuItems["Fetch"])
        waitForLabel(row("data-pipeline"), containing: "Fetching")
        attach("14-operation-in-progress")
        tap(row("data-pipeline"))

        expand("billing-service")
        let error = element("action-error")
        XCTAssertTrue(error.waitForExistence(timeout: 3))
        waitForText("Sign in once in Terminal")
        attach("15-authentication-failure")
        tap(row("billing-service"))

        expand("mobile-app")
        let pull = element("pull-button")
        XCTAssertTrue(pull.waitForExistence(timeout: 3))
        // It appears as the row's actions load; a click while it's still settling is lost.
        wait(for: [expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: pull)], timeout: 10)
        waitUntilStill(pull)
        tap(pull)
        waitForText("The pull stopped with conflicts in")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Open in'")).firstMatch.exists)
        XCTAssertTrue(element("operation-notice").waitForExistence(timeout: 5), "the merge it left is explained")
        attach("16-pull-conflict")
        tap(row("mobile-app"))
    }

    /// Git's own edge cases (Phase 8): an unfinished merge, detached HEAD, a renamed branch and a submodule.
    private func gitEdgeCases() {
        expand("infra")
        XCTAssertTrue(element("operation-notice").waitForExistence(timeout: 3))
        waitForLabel(row("infra"), containing: "merging")
        XCTAssertFalse(element("commit-push-button").isEnabled, "README.md still has conflict markers")
        attach("git-merge-in-progress")
        tap(row("infra"))

        expand("docs-site")
        waitForLabel(row("docs-site"), containing: "detached at")
        XCTAssertTrue(element("commit-button").waitForExistence(timeout: 3))
        // (infra's well fades out as docs-site's appears.)
        XCTAssertTrue(element("commit-push-button").waitForNonExistence(timeout: 3), "nothing to push a detached HEAD to")
        attach("git-detached-head")
        tap(row("docs-site"))

        expand("track-api")
        waitForLabel(row("track-api"), containing: "trunk")
        XCTAssertTrue(element("push-button").waitForExistence(timeout: 3))
        tap(element("push-button"))
        waitForText("This branch was renamed")
        attach("git-renamed-branch")
        tap(row("track-api"))

        expand("app-shell")
        let submodule = element("file-row-vendor/design-tokens")
        XCTAssertTrue(submodule.waitForExistence(timeout: 3))
        XCTAssertTrue(submodule.label.contains("vendor/design-tokens, submodule"), submodule.label)
        submodule.hover()
        XCTAssertFalse(app.buttons["Discard changes to design-tokens…"].exists, "submodules are shown, not managed")
        attach("git-submodule")
    }

    // MARK: - Helpers

    private func launch(_ scenario: String) {
        app.launchArguments = ["-HootDemo", scenario, "-HootOpenPopoverOnLaunch", "-appearance", appearance]
        app.launch()
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func row(_ name: String) -> XCUIElement {
        element("repo-row-\(name)")
    }

    /// Expands a row once the list has stopped re-sorting (statuses arrive one by one after launch),
    /// then waits for the list to scroll it to the top.
    private func expand(_ name: String) {
        XCTAssertTrue(row(name).waitForExistence(timeout: 20), name)
        for _ in 0 ..< 3 {
            waitUntilStill(row(name))
            tap(row(name))
            waitUntilStill(row(name))
            if !expandedAnotherRow(than: name) {
                return
            }
        }
        XCTFail("\(name) didn't expand: the click kept landing on another row")
    }

    /// Whether the click landed on a neighbour that was still sliding into place: the open row's
    /// tabs sit under some other row. Rows that open without tabs (errors, checking) count as fine.
    private func expandedAnotherRow(than name: String) -> Bool {
        let tab = app.buttons["History"]
        guard tab.exists else { return false }
        let top = row(name).frame.maxY
        let bottom = tab.frame.minY
        guard bottom > top else { return true }
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'repo-row-'"))
        return rows.allElementsBoundByIndex.contains { $0.frame.midY > top && $0.frame.midY < bottom }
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

    /// Points at the element, then clicks, as a person does. A click synthesized where content has
    /// just scrolled into place, with no pointer movement before it, is dropped by AppKit.
    private func tap(_ element: XCUIElement) {
        element.hover()
        element.click()
    }

    private func waitForLabel(_ element: XCUIElement, containing value: String, timeout: TimeInterval = 20) {
        let predicate = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", value, value)
        wait(for: [expectation(for: predicate, evaluatedWith: element)], timeout: timeout)
    }

    /// Waits for text anywhere in the popover.
    private func waitForText(_ value: String, timeout: TimeInterval = 20) {
        let predicate = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", value, value)
        let match = app.dialogs["hoot-popover"].descendants(matching: .any).matching(predicate).firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: timeout), "“\(value)” appears")
    }

    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.dialogs["hoot-popover"].screenshot())
        attachment.name = "\(name)-\(appearance)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
