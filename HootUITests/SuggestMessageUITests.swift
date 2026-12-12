import XCTest

/// Suggest Message (Phase 23) against the demo provider (`-HootDemoCommitMessages`): a suggestion
/// fills the field and ⌘Z gives back what was typed, ⌥⌘M, Cancel, a failure with Open Settings, and
/// Settings → Commit Messages. Never uses Apple's model, the Keychain or the network.
@MainActor
final class SuggestMessageUITests: XCTestCase {
    private var app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        app.terminate()
    }

    private func launch(_ mode: String?, appearance: String = "light", extra: [String] = []) {
        app.launchArguments = extra + [
            "-HootDemo", "mixed", "-HootOpenPopoverOnLaunch", "-appearance", appearance,
            "-HootDefaultsSuite", "io.github.yulianggoh.hoot.uitests.suggest-\(UUID().uuidString)",
        ] + (mode.map { ["-HootDemoCommitMessages", $0] } ?? [])
        app.launch()
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private var message: XCUIElement {
        element("commit-message")
    }

    private func tap(_ element: XCUIElement) {
        element.hover()
        element.click()
    }

    private func waitForValue(_ element: XCUIElement, _ value: String, timeout: TimeInterval = 10) {
        let predicate = NSPredicate(format: "value == %@", value)
        wait(for: [expectation(for: predicate, evaluatedWith: element)], timeout: timeout)
    }

    private func waitForLabel(_ element: XCUIElement, containing value: String, timeout: TimeInterval = 10) {
        let predicate = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", value, value)
        wait(for: [expectation(for: predicate, evaluatedWith: element)], timeout: timeout)
    }

    /// Expands a row once the list has stopped re-sorting.
    private func expand(_ name: String) {
        let row = element("repo-row-\(name)")
        XCTAssertTrue(row.waitForExistence(timeout: 20), name)
        var frame = row.frame
        var stillFor = 0
        for _ in 0 ..< 40 where stillFor < 3 {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
            stillFor = row.frame == frame ? stillFor + 1 : 0
            frame = row.frame
        }
        tap(row)
        XCTAssertTrue(message.waitForExistence(timeout: 5))
    }

    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.dialogs["hoot-popover"].screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testSuggestThenUndoLight() {
        suggestThenUndo(appearance: "light")
    }

    func testSuggestThenUndoDark() {
        suggestThenUndo(appearance: "dark")
    }

    private func suggestThenUndo(appearance: String) {
        launch("ready", appearance: appearance)
        expand("track-api")
        tap(message)
        message.typeText("wip")
        attach("before-\(appearance)")

        tap(element("suggest-message"))
        waitForValue(message, "Update README.md\n\nTouches 4 files.")
        XCTAssertTrue(element("commit-push-button").isEnabled, "ready to commit, but nothing was committed")
        XCTAssertTrue(element("repo-row-track-api").label.contains("4 changed files"))
        attach("suggested-\(appearance)")

        tap(message)
        message.typeKey("z", modifierFlags: .command)
        waitForValue(message, "wip")

        // ⌥⌘M from the field asks again, for the files still selected.
        tap(app.checkBoxes["Include README.md in commit"])
        tap(message)
        message.typeKey("m", modifierFlags: [.command, .option])
        waitForLabel(message, containing: "Touches 3 files.")
        XCTAssertFalse((message.value as? String ?? "").contains("README.md"))
    }

    func testCancel() {
        launch("slow")
        expand("track-api")
        tap(message)
        message.typeText("mine")
        tap(element("suggest-message"))
        let cancel = element("cancel-suggestion")
        XCTAssertTrue(cancel.waitForExistence(timeout: 3))
        attach("writing")
        tap(cancel)
        XCTAssertTrue(element("suggest-message").waitForExistence(timeout: 3))
        XCTAssertEqual(message.value as? String, "mine")
    }

    func testFailureOffersSettings() {
        launch("failing")
        expand("track-api")
        tap(element("suggest-message"))
        let error = element("suggestion-error")
        XCTAssertTrue(error.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Claude rejected the API key"].exists)
        attach("failed")
        tap(app.buttons["Open Settings"])
        let window = app.windows["settings-window"]
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        XCTAssertTrue(element("commit-message-provider").waitForExistence(timeout: 5), "opens at Commit Messages")
    }

    /// Off in demo runs until chosen: choosing Claude shows the key and what's sent, and the button.
    func testSettingsPane() {
        launch(nil)
        expand("track-api")
        XCTAssertFalse(element("suggest-message").exists, "off until chosen")
        tap(element("settings-button"))
        let window = app.windows["settings-window"]
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        window.toolbars.buttons["Commit Messages"].click()
        XCTAssertTrue(element("commit-message-provider").waitForExistence(timeout: 5))
        waitForLabel(element("whats-sent"), containing: "nothing is sent")

        window.radioButtons["Claude"].click()
        let field = element("claude-key-field")
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        waitForLabel(element("whats-sent"), containing: "never sent, not even their names")
        tap(field)
        field.typeText("sk-ant-demo\n")
        waitForLabel(element("claude-key-status"), containing: "Saved in your Keychain")
        tap(element("test-claude-key"))
        waitForLabel(element("claude-key-status"), containing: "Claude accepted the key")
        let shot = XCTAttachment(screenshot: window.screenshot())
        shot.name = "settings"
        shot.lifetime = .keepAlways
        add(shot)

        window.buttons[XCUIIdentifierCloseWindow].click()
        XCTAssertTrue(element("suggest-message").waitForExistence(timeout: 5), "shown once a provider is chosen")
    }

    /// On a screen too short for it (faked with `-HootSettingsMaxHeight`), Commit Messages with Claude
    /// scrolls with the trackpad and nothing overlaps the toolbar.
    func testShortScreenScrolls() {
        launch(nil, extra: ["-HootSettingsMaxHeight", "300"])
        expand("track-api")
        tap(element("settings-button"))
        let window = app.windows["settings-window"]
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        window.toolbars.buttons["Commit Messages"].click()
        XCTAssertTrue(element("commit-message-provider").waitForExistence(timeout: 5))
        waitForLabel(element("whats-sent"), containing: "nothing is sent")
        window.radioButtons["Claude"].click()
        XCTAssertTrue(element("claude-key-field").waitForExistence(timeout: 3))
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.8))
        shoot(window, "short screen, top")

        let toolbar = window.toolbars.firstMatch.frame
        let picker = element("commit-message-provider").frame
        XCTAssertGreaterThanOrEqual(picker.minY, toolbar.maxY - 1, "the pane starts below the toolbar")
        let sent = element("whats-sent")
        XCTAssertFalse(window.frame.contains(CGPoint(x: sent.frame.midX, y: sent.frame.maxY)), "the end is out of view")

        // Scroll with the trackpad over the pane's middle.
        let middle = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        for _ in 0 ..< 6 {
            middle.scroll(byDeltaX: 0, deltaY: -150)
        }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.8))
        shoot(window, "short screen, scrolled")
        XCTAssertTrue(window.frame.contains(CGPoint(x: sent.frame.midX, y: sent.frame.maxY - 2)), "scrolled to the end")
        XCTAssertLessThanOrEqual(window.frame.height, 300 + toolbar.maxY - window.frame.minY + 1, "capped at the short screen")
    }

    private func shoot(_ window: XCUIElement, _ name: String) {
        let shot = XCTAttachment(screenshot: window.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Claude, then back to On This Mac, then Claude and Off: each time the pane starts under the
    /// toolbar and the window fits it, with nothing left over or cut off.
    func testSwitchingProvidersResizesTheWindow() {
        launch(nil)
        expand("track-api")
        tap(element("settings-button"))
        let window = app.windows["settings-window"]
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        window.toolbars.buttons["Commit Messages"].click()
        waitForLabel(element("whats-sent"), containing: "nothing is sent")
        for provider in ["Claude", "On This Mac", "Claude", "Off", "On This Mac"] {
            window.radioButtons[provider].click()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
            shoot(window, provider)
            XCTAssertEqual(window.radioButtons[provider].value as? Int, 1, "\(provider) is chosen")
            let toolbar = window.toolbars.firstMatch.frame
            let picker = element("commit-message-provider").frame
            let sent = element("whats-sent").frame
            XCTAssertGreaterThanOrEqual(picker.minY, toolbar.maxY - 1, "\(provider): the pane starts below the toolbar")
            XCTAssertLessThanOrEqual(sent.maxY, window.frame.maxY + 1, "\(provider): the end isn't cut off")
            XCTAssertLessThan(window.frame.maxY - sent.maxY, 60, "\(provider): no empty space left at the bottom")
        }
    }
}
