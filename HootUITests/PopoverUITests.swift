import XCTest

/// Drives the real app: opens the popover, types, presses keys and checks what's on screen.
/// Run with `make uitest`. Needs macOS UI automation permission on the machine.
@MainActor
final class PopoverUITests: XCTestCase {
    private var app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
        app.launchArguments = ["-HootOpenPopoverOnLaunch"]
        app.launch()
    }

    override func tearDown() {
        app.terminate()
    }

    private var searchField: XCUIElement {
        app.descendants(matching: .any)["search-field"]
    }

    func testPopoverOpensWithSearchFocused() {
        XCTAssertTrue(searchField.waitForExistence(timeout: 5))
        XCTAssertEqual(searchField.value(forKey: "hasKeyboardFocus") as? Bool, true)
        XCTAssertTrue(searchField.isHittable, "the popover is on screen")
        XCTAssertTrue(app.staticTexts["No repositories yet"].exists)
    }

    func testFooterShowsDetectedGit() {
        let summary = app.descendants(matching: .any)["git-summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        let predicate = NSPredicate(format: "value CONTAINS 'git version' OR label CONTAINS 'git version'")
        expectation(for: predicate, evaluatedWith: summary)
        waitForExpectations(timeout: 5)
    }

    func testEscapeClearsSearchThenCloses() {
        XCTAssertTrue(searchField.waitForExistence(timeout: 5))
        searchField.typeText("track")
        // Keystrokes made by a person using the Mac during the test can also land here, so only check it's non-empty.
        XCTAssertTrue((searchField.value as? String ?? "").contains("track"))

        searchField.typeKey(.escape, modifierFlags: [])
        XCTAssertEqual(searchField.value as? String ?? "", "", "first Esc clears the search")
        XCTAssertTrue(searchField.exists, "popover stays open after the first Esc")

        searchField.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(searchField.waitForNonExistence(timeout: 3), "second Esc closes the popover")
    }

    func testGlobalHotKeyTogglesPopover() {
        XCTAssertTrue(searchField.waitForExistence(timeout: 5))
        app.typeKey("g", modifierFlags: [.command, .option])
        XCTAssertTrue(searchField.waitForNonExistence(timeout: 3), "⌥⌘G closes the popover")
        app.typeKey("g", modifierFlags: [.command, .option])
        XCTAssertTrue(searchField.waitForExistence(timeout: 3), "⌥⌘G opens it again")
    }

    func testStatusItemTogglesPopover() throws {
        XCTAssertTrue(searchField.waitForExistence(timeout: 5))
        let statusItem = app.statusItems.firstMatch
        // macOS hides menu bar items that don't fit (e.g. behind the notch). Then there's nothing to click;
        // the hotkey test covers opening, and PopoverPlacementTests cover placement without an icon.
        try XCTSkipUnless(statusItem.waitForExistence(timeout: 3), "Menu bar icon is hidden on this display")
        statusItem.click()
        XCTAssertTrue(searchField.waitForNonExistence(timeout: 3), "clicking the bird closes the popover")
        statusItem.click()
        XCTAssertTrue(searchField.waitForExistence(timeout: 3), "clicking the bird opens it")
    }

    func testSettingsButtonOpensSettingsWindow() {
        let settingsButton = app.descendants(matching: .any)["settings-button"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 5))
        settingsButton.click()
        XCTAssertTrue(app.windows["settings-window"].waitForExistence(timeout: 3))
        XCTAssertFalse(searchField.exists, "opening Settings closes the popover")
    }
}
