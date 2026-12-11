import XCTest

/// The Settings window against fixture repositories (`-HootDemo mixed`). Settings are kept in a
/// separate defaults suite that starts empty each launch, and launch at login is simulated, so
/// these tests never change your own preferences or login items.
@MainActor
final class SettingsUITests: XCTestCase {
    private var app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        app.terminate()
    }

    private func launch(_ extra: [String] = []) {
        app.launchArguments = [
            "-HootDemo", "mixed",
            "-HootOpenPopoverOnLaunch",
            "-HootDefaultsSuite", "io.github.yulianggoh.hoot.uitests",
        ] + extra
        app.launch()
    }

    private var window: XCUIElement {
        app.windows["settings-window"]
    }

    /// Clicks once the element has stopped moving (rows re-sort and expand with an animation, so a
    /// frame read mid-move sends the click elsewhere), hovering first as AppKit needs after a layout change.
    private func tap(_ element: XCUIElement) {
        var frame = element.frame
        for _ in 0 ..< 20 {
            Thread.sleep(forTimeInterval: 0.1)
            let now = element.frame
            if now == frame {
                break
            }
            frame = now
        }
        element.hover()
        element.click()
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func waitForLabel(_ element: XCUIElement, containing value: String, timeout: TimeInterval = 10) {
        let predicate = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", value, value)
        wait(for: [expectation(for: predicate, evaluatedWith: element)], timeout: timeout)
    }

    private func openSettings(_ pane: String? = nil) {
        let gear = element("settings-button")
        XCTAssertTrue(gear.waitForExistence(timeout: 20), "the popover is open")
        XCTAssertTrue(element("repo-row-track-api").waitForExistence(timeout: 20), "repositories loaded")
        gear.click()
        XCTAssertTrue(window.waitForExistence(timeout: 3), "Settings opens")
        if let pane {
            show(pane)
        }
    }

    private func show(_ pane: String) {
        window.toolbars.buttons[pane].click()
    }

    private func togglePopover() {
        app.typeKey("g", modifierFlags: [.command, .option])
    }

    func testEveryPaneLightAndDark() {
        launch(["-appearance", "light"])
        openSettings()
        for pane in ["General", "Appearance", "Repositories", "Git & Refresh", "Accounts"] {
            show(pane)
            attach(window, "settings-\(pane)-light")
        }
        show("Appearance")
        window.radioButtons["Dark"].click()
        for pane in ["General", "Appearance", "Repositories", "Git & Refresh", "Accounts"] {
            show(pane)
            attach(window, "settings-\(pane)-dark")
        }
    }

    /// Spec 4.2: switching theme doesn't reset the expanded repository or a half-typed message.
    func testAppearanceAppliesAtOnceAndKeepsPopoverState() {
        launch(["-appearance", "light"])
        XCTAssertTrue(element("repo-row-track-api").waitForExistence(timeout: 20))
        tap(element("repo-row-track-api"))
        let message = element("commit-message")
        XCTAssertTrue(message.waitForExistence(timeout: 3))
        tap(message)
        message.typeText("Half-written")
        attach(app.dialogs["hoot-popover"], "popover-before-theme")

        openSettings("Appearance")
        window.radioButtons["Dark"].click()
        XCTAssertEqual(window.radioButtons["Dark"].value as? Int, 1, "Dark is selected")
        togglePopover()
        XCTAssertTrue(app.dialogs["hoot-popover"].waitForExistence(timeout: 3), "the shortcut opens the popover")
        XCTAssertTrue(message.waitForExistence(timeout: 3), "still expanded")
        XCTAssertEqual(message.value as? String, "Half-written")
        attach(app.dialogs["hoot-popover"], "popover-after-theme")
    }

    func testRepositoriesPaneAddsAndRemoves() {
        launch()
        openSettings("Repositories")
        let list = element("settings-repositories")
        XCTAssertTrue(list.waitForExistence(timeout: 3))
        XCTAssertFalse(element("settings-remove").exists, "nothing selected")

        // Remove: confirm, and the folder is left alone.
        element("settings-repo-data-pipeline").click()
        element("settings-remove").click()
        let alert = app.sheets.firstMatch.exists ? app.sheets.firstMatch : app.dialogs.firstMatch
        XCTAssertTrue(app.buttons["Remove"].waitForExistence(timeout: 3))
        attach(alert, "remove-confirmation")
        app.buttons["Remove"].click()
        waitForLabel(element("settings-repositories-message"), containing: "Removed data-pipeline from Hoot.")
        XCTAssertFalse(element("settings-repo-data-pipeline").exists)

        // Add a folder that isn't a repository, then this repository.
        add(path: "/System")
        waitForLabel(element("settings-repositories-message"), containing: "System isn’t in a Git repository")
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        add(path: root.path)
        waitForLabel(element("settings-repositories-message"), containing: "Added \(root.lastPathComponent).")
        XCTAssertTrue(element("settings-repo-\(root.lastPathComponent)").waitForExistence(timeout: 3))
        attach(window, "repositories-after")

        // The popover shows the same list.
        togglePopover()
        XCTAssertTrue(element("repo-row-\(root.lastPathComponent)").waitForExistence(timeout: 10))
        XCTAssertFalse(element("repo-row-data-pipeline").exists)
    }

    /// The list is shorter than the 9 repositories: the last ones are reached by scrolling.
    func testRepositoriesListScrolls() {
        launch()
        openSettings("Repositories")
        let list = element("settings-repositories")
        XCTAssertTrue(list.waitForExistence(timeout: 3))
        let rows = list.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'settings-repo-'"))
        let last = rows.allElementsBoundByIndex.max { $0.frame.maxY < $1.frame.maxY }
        guard let last else { return XCTFail("no rows") }
        let before = last.frame.maxY
        XCTAssertGreaterThan(before, list.frame.maxY, "the last row starts out of sight")

        list.hover()
        list.scroll(byDeltaX: 0, deltaY: -400)
        let scrolled = expectation(for: NSPredicate { _, _ in last.frame.maxY <= list.frame.maxY + 1 }, evaluatedWith: nil)
        wait(for: [scrolled], timeout: 3)
        XCTAssertLessThan(last.frame.maxY, before)
        attach(window, "repositories-scrolled")
    }

    /// Types a path into the folder picker (⇧⌘G) and adds it.
    private func add(path: String) {
        element("settings-add").click()
        let picker = app.sheets.firstMatch.exists ? app.sheets.firstMatch : app.dialogs["Add Repository"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText(path + "\n")
        let addButton = picker.buttons["Add"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 3))
        addButton.click()
    }

    func testShortcutCanBeRecordedAndUsed() {
        launch()
        openSettings("General")
        let recorder = element("hotkey-recorder")
        XCTAssertTrue(recorder.waitForExistence(timeout: 3))
        waitForLabel(recorder, containing: "⌥⌘G")
        recorder.click()
        waitForLabel(recorder, containing: "Recording")
        // Without ⌘, ⌥ or ⌃ it isn't accepted.
        app.typeKey("h", modifierFlags: [])
        waitForLabel(recorder, containing: "Recording")
        app.typeKey("h", modifierFlags: [.control, .option])
        waitForLabel(recorder, containing: "⌃⌥H")
        attach(window, "shortcut-recorded")

        let search = element("search-field")
        app.typeKey("h", modifierFlags: [.control, .option])
        XCTAssertTrue(search.waitForExistence(timeout: 3), "the new shortcut opens the popover")
        togglePopover()
        XCTAssertTrue(search.exists, "⌥⌘G no longer does anything")
        app.typeKey("h", modifierFlags: [.control, .option])
        XCTAssertTrue(search.waitForNonExistence(timeout: 3), "and closes it")
    }

    /// The version, and the update check's switch (on by default). Check Now isn't pressed: it would
    /// ask GitHub.
    func testGeneralShowsVersionAndUpdates() {
        launch()
        openSettings("General")
        let version = element("app-version")
        XCTAssertTrue(version.waitForExistence(timeout: 3))
        let text = version.value as? String ?? version.label
        XCTAssertNotNil(text.range(of: #"^\d+\.\d+(\.\d+)?$"#, options: .regularExpression), "a version number: \(text)")
        XCTAssertEqual(element("check-for-updates").value as? Int, 1, "checks automatically by default")
        XCTAssertTrue(element("check-now").exists)
        attach(window, "settings-general-updates")
    }

    /// Phase 17: "Notify about new commits on remotes" is in General and off by default. (Turning it
    /// on asks macOS, so it's covered by `NotificationsTests` with a stand-in and checked by hand.)
    func testGeneralShowsNotificationsOffByDefault() {
        launch()
        openSettings("General")
        let toggle = element("notify-new-commits")
        XCTAssertTrue(toggle.waitForExistence(timeout: 3))
        XCTAssertEqual(toggle.value as? Int, 0)
        XCTAssertFalse(element("notifications-blocked").exists)
        attach(window, "settings-general-notifications")
    }

    func testGeneralOptions() {
        launch()
        openSettings("General")
        let login = element("launch-at-login")
        XCTAssertTrue(login.waitForExistence(timeout: 3))
        XCTAssertEqual(login.value as? Int, 0)
        login.click()
        XCTAssertEqual(login.value as? Int, 1)
        XCTAssertFalse(element("launch-at-login-error").exists)

        window.radioButtons["Owl only"].click()
        XCTAssertTrue(window.radioButtons["Owl only"].isSelected)
        let statusItem = app.statusItems.firstMatch
        if statusItem.exists {
            XCTAssertEqual(statusItem.title, "", "no count next to the owl")
        }
        window.radioButtons["Owl and changed-file count"].click()
        if statusItem.exists {
            XCTAssertEqual(statusItem.title, "11", "4 + 7 changed files")
        }
    }

    func testGitAndRefreshOptions() {
        launch()
        openSettings("Git & Refresh")
        let fetch = element("auto-fetch-picker")
        XCTAssertTrue(fetch.waitForExistence(timeout: 3))
        fetch.click()
        app.menuItems["Off"].click()
        togglePopover()
        waitForLabel(element("footer"), containing: "Auto-fetch off")
        element("settings-button").click()
        show("Git & Refresh")
        let status = element("git-status")
        waitForLabel(status, containing: "Using /")
        let path = element("git-path-field")
        path.click()
        path.typeText("/nope/git\n")
        waitForLabel(status, containing: "There’s no git Hoot can run at /nope/git")
        attach(window, "git-path-problem")
        window.buttons["Find Git Automatically"].click()
        waitForLabel(status, containing: "Using /")
    }

    /// Phase 20: pull request status is off for every host; a pasted token is saved and tested. Demo
    /// runs keep tokens in memory and answer from a demo forge: nothing reaches your Keychain or GitHub.
    func testAccountsPane() {
        launch()
        openSettings("Accounts")
        XCTAssertTrue(element("accounts-empty").waitForExistence(timeout: 3), "no accounts until one is added")

        // GitHub on github.com: the host left empty. The new account is selected.
        tap(element("add-account"))
        tap(element("add-account-confirm"))
        let github = element("pull-requests-toggle-github.com")
        XCTAssertTrue(github.waitForExistence(timeout: 3))
        XCTAssertEqual(github.value as? Int, 1, "on once added")
        waitForLabel(element("token-source-github.com"), containing: "No token yet")
        XCTAssertFalse(element("test-connection-github.com").isEnabled, "nothing to test yet")

        let field = element("token-field-github.com")
        tap(field)
        field.typeText("ghp_demo\n")
        waitForLabel(element("token-source-github.com"), containing: "personal access token")
        waitForLabel(element("connection-result-github.com"), containing: "Connected as hoot-demo")

        // A self-hosted GitLab, then the same host again.
        tap(element("add-account"))
        tap(element("add-account-platform"))
        app.menuItems["GitLab"].click()
        let host = element("add-account-host")
        tap(host)
        host.typeText("https://git.example.com/\n")
        XCTAssertTrue(element("pull-requests-toggle-git.example.com").waitForExistence(timeout: 3))
        XCTAssertTrue(element("account-row-github.com").exists, "both are listed")
        tap(element("add-account"))
        tap(element("add-account-platform"))
        app.menuItems["GitLab"].click()
        tap(host)
        host.typeText("git.example.com\n")
        waitForLabel(element("add-account-problem"), containing: "already in the list")
        app.typeKey(.escape, modifierFlags: [])
        attach(window, "accounts-two")

        tap(element("account-row-github.com"))
        // Below the account's SSH steps: the list scrolls inside its fixed height.
        let remove = element("remove-account-github.com")
        let list = window.scrollViews["settings-accounts"].firstMatch
        for _ in 0 ..< 10 where !list.frame.contains(remove.frame) {
            list.scroll(byDeltaX: 0, deltaY: list.frame.midY - remove.frame.midY)
            Thread.sleep(forTimeInterval: 0.2)
        }
        tap(remove)
        let confirm = app.buttons["Remove Account"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 3), "removing asks first")
        confirm.click()
        XCTAssertTrue(element("account-row-github.com").waitForNonExistence(timeout: 3))
        XCTAssertTrue(element("account-row-git.example.com").exists)
    }

    private func attach(_ element: XCUIElement, _ name: String) {
        let attachment = XCTAttachment(screenshot: element.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
