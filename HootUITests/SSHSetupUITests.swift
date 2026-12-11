import XCTest

/// Settings → Accounts → Git over SSH against the demo's SSH (`-HootDemo mixed`): keys and
/// `known_hosts` go to a folder in the temporary directory, `ssh` is answered by the demo (github.com
/// accepts a key; gitlab.com needs its host key trusted, then a key), and nothing reaches `~/.ssh`,
/// the Keychain or a real server.
@MainActor
final class SSHSetupUITests: XCTestCase {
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
            "-HootDefaultsSuite", "io.github.yulianggoh.hoot.uitests.ssh",
        ]
        app.launch()
    }

    private var window: XCUIElement {
        app.windows["settings-window"]
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    /// The accounts list scrolls inside a fixed height, so an open account's lower steps may be out of view.
    private func scrollIntoView(_ element: XCUIElement) {
        let list = window.scrollViews["settings-accounts"].firstMatch
        guard list.exists else { return }
        for _ in 0 ..< 10 {
            let visible = list.frame
            let frame = element.frame
            if visible.contains(frame) || frame.isEmpty {
                return
            }
            // Bring its middle to the list's middle.
            list.scroll(byDeltaX: 0, deltaY: visible.midY - frame.midY)
            Thread.sleep(forTimeInterval: 0.2)
        }
    }

    /// Clicks once the element has stopped moving, hovering first as AppKit needs after a layout change.
    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "\(element) exists")
        scrollIntoView(element)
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

    private func waitForLabel(_ element: XCUIElement, containing value: String, timeout: TimeInterval = 10) {
        let predicate = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", value, value)
        wait(for: [expectation(for: predicate, evaluatedWith: element)], timeout: timeout)
    }

    private func openAccounts() {
        let gear = element("settings-button")
        XCTAssertTrue(gear.waitForExistence(timeout: 20), "the popover is open")
        XCTAssertTrue(element("repo-row-track-api").waitForExistence(timeout: 20), "repositories loaded")
        gear.click()
        XCTAssertTrue(window.waitForExistence(timeout: 3), "Settings opens")
        window.toolbars.buttons["Accounts"].click()
    }

    private func addAccount(gitLab: Bool) {
        tap(element("add-account"))
        if gitLab {
            tap(element("add-account-platform"))
            app.menuItems["GitLab"].click()
        }
        tap(element("add-account-confirm"))
    }

    func testChecklistLight() {
        runChecklist(appearance: "Light")
    }

    func testChecklistDark() {
        runChecklist(appearance: "Dark")
    }

    /// gitlab.com from nothing: trust its host key (matching what GitLab publishes), generate a key with
    /// a passphrase, and SSH works. github.com already accepts a key.
    private func runChecklist(appearance: String) {
        launch(appearance: appearance)
        openAccounts()

        addAccount(gitLab: true)
        let hostKey = element("ssh-step-host-key-gitlab.com")
        waitForLabel(hostKey, containing: "Host key not trusted yet")
        waitForLabel(element("ssh-step-key-gitlab.com"), containing: "Step 2 of 3, Key")
        waitForLabel(element("account-row-gitlab.com"), containing: "SSH needs attention")
        attach(window, "ssh-1-host-key-\(appearance)")

        // Step 1: the fingerprints, checked against GitLab's.
        tap(element("ssh-trust-gitlab.com"))
        waitForLabel(element("ssh-verdict"), containing: "match the fingerprints GitLab publishes")
        attach(app.sheets.firstMatch, "ssh-trust-sheet-\(appearance)")
        tap(element("ssh-trust-confirm"))
        waitForLabel(hostKey, containing: "Host key trusted")
        waitForLabel(element("ssh-step-key-gitlab.com"), containing: "No key accepted")

        // Step 2: a passphrase typed twice must match.
        tap(element("ssh-generate-gitlab.com"))
        let passphrase = element("ssh-passphrase")
        tap(passphrase)
        passphrase.typeText("demo passphrase")
        let confirm = element("ssh-passphrase-confirm")
        tap(confirm)
        confirm.typeText("demo passphrasf")
        tap(element("ssh-generate-confirm"))
        XCTAssertTrue(element("ssh-passphrase-problem").waitForExistence(timeout: 3), "a mismatch is caught")
        confirm.typeKey(.delete, modifierFlags: [])
        confirm.typeText("e")
        XCTAssertTrue(element("ssh-config-preview").exists, "the config block is shown before it's added")
        // With no token, adding the key on the site would open gitlab.com in the browser.
        let upload = element("ssh-upload-toggle")
        tap(upload)
        XCTAssertEqual(upload.value as? Int, 0)
        attach(app.sheets.firstMatch, "ssh-generate-sheet-\(appearance)")
        tap(element("ssh-generate-confirm"))

        waitForLabel(element("ssh-step-key-gitlab.com"), containing: "Key accepted, signed in as hoot-demo", timeout: 20)
        waitForLabel(element("ssh-step-repositories-gitlab.com"), containing: "No repositories in Hoot use this host")
        waitForLabel(element("account-row-gitlab.com"), containing: "SSH works")
        attach(window, "ssh-2-works-\(appearance)")

        // Check Again shows it's checking, then when it last checked.
        tap(element("ssh-check-gitlab.com"))
        waitForLabel(element("ssh-checked-gitlab.com"), containing: "Checked")
        waitForLabel(element("ssh-step-key-gitlab.com"), containing: "signed in as hoot-demo")

        // github.com accepts a key already: every step is done without a click.
        addAccount(gitLab: false)
        waitForLabel(element("ssh-step-host-key-github.com"), containing: "Host key trusted")
        waitForLabel(element("ssh-step-key-github.com"), containing: "Key accepted, signed in as hoot-demo")
        XCTAssertFalse(element("ssh-trust-github.com").exists)
        XCTAssertFalse(element("ssh-generate-github.com").exists)
    }

    func testAccessibilityAudit() throws {
        launch(appearance: "Light")
        openAccounts()
        addAccount(gitLab: true)
        waitForLabel(element("ssh-step-host-key-gitlab.com"), containing: "Host key not trusted yet")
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

    private func attach(_ element: XCUIElement, _ name: String) {
        let attachment = XCTAttachment(screenshot: element.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
