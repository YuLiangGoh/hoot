import XCTest

/// Drives the real app: opens the popover, types, presses keys and checks what's on screen.
/// Run with `make uitest`. Needs macOS UI automation permission on the machine.
@MainActor
final class PopoverUITests: XCTestCase {
    private var app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
        // Fixture repositories, so the tests never read or change your own list.
        app.launchArguments = ["-HootDemo", "mixed", "-HootOpenPopoverOnLaunch"]
        app.launch()
    }

    override func tearDown() {
        app.terminate()
    }

    private var searchField: XCUIElement {
        app.descendants(matching: .any)["search-field"]
    }

    func testPopoverOpensWithSearchFocused() {
        XCTAssertTrue(searchField.waitForExistence(timeout: 20))
        // Focus lands as the popover becomes key, a moment after the field appears.
        expectation(for: NSPredicate(format: "hasKeyboardFocus == true"), evaluatedWith: searchField)
        waitForExpectations(timeout: 2)
        XCTAssertTrue(searchField.isHittable, "the popover is on screen")
    }

    func testFooterCountsRepositories() {
        let footer = app.descendants(matching: .any)["footer"]
        XCTAssertTrue(footer.waitForExistence(timeout: 20))
        // Static text: what it reads is its value.
        let predicate = NSPredicate(format: "value ENDSWITH ', 9 repositories'")
        expectation(for: predicate, evaluatedWith: footer)
        waitForExpectations(timeout: 10)
    }

    func testEscapeClearsSearchThenLeavesItThenCloses() {
        XCTAssertTrue(searchField.waitForExistence(timeout: 20))
        searchField.typeText("track")
        // Keystrokes made by a person using the Mac during the test can also land here, so only check it's non-empty.
        XCTAssertTrue((searchField.value as? String ?? "").contains("track"))

        searchField.typeKey(.escape, modifierFlags: [])
        XCTAssertEqual(searchField.value as? String ?? "", "", "first Esc clears the search")
        searchField.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(searchField.exists, "second Esc leaves the field; the popover stays open")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(searchField.waitForNonExistence(timeout: 3), "third Esc closes the popover")
    }

    func testGlobalHotKeyTogglesPopover() {
        XCTAssertTrue(searchField.waitForExistence(timeout: 20))
        app.typeKey("g", modifierFlags: [.command, .option])
        XCTAssertTrue(searchField.waitForNonExistence(timeout: 3), "⌥⌘G closes the popover")
        app.typeKey("g", modifierFlags: [.command, .option])
        XCTAssertTrue(searchField.waitForExistence(timeout: 3), "⌥⌘G opens it again")
    }

    func testStatusItemTogglesPopover() throws {
        XCTAssertTrue(searchField.waitForExistence(timeout: 20))
        let statusItem = app.statusItems.firstMatch
        // macOS hides menu bar items that don't fit (e.g. behind the notch). Then there's nothing to click;
        // the hotkey test covers opening, and PopoverPlacementTests cover placement without an icon.
        try XCTSkipUnless(statusItem.waitForExistence(timeout: 3), "Menu bar icon is hidden on this display")
        statusItem.click()
        XCTAssertTrue(searchField.waitForNonExistence(timeout: 3), "clicking the owl closes the popover")
        statusItem.click()
        XCTAssertTrue(searchField.waitForExistence(timeout: 3), "clicking the owl opens it")
    }

    func testCommandQQuitsFromThePopover() {
        XCTAssertTrue(searchField.waitForExistence(timeout: 20))
        app.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 5), "⌘Q quits Hoot")
    }

    /// Right-clicking the owl shows Settings…, Check for Updates… and Quit Hoot.
    func testOwlMenuQuits() throws {
        XCTAssertTrue(searchField.waitForExistence(timeout: 20))
        let statusItem = app.statusItems.firstMatch
        try XCTSkipUnless(statusItem.waitForExistence(timeout: 3), "Menu bar icon is hidden on this display")
        statusItem.rightClick()
        // The app's own (hidden) menu has a Quit Hoot too; the owl's is the one on screen.
        let checkForUpdates = app.menuItems["Check for Updates…"]
        XCTAssertTrue(checkForUpdates.waitForExistence(timeout: 3), "the owl's menu opens")
        let quit = app.menuItems.matching(NSPredicate(format: "title == 'Quit Hoot'")).allElementsBoundByIndex
            .first { $0.isHittable }
        XCTAssertNotNil(quit, "Quit Hoot is in the owl's menu")
        XCTAssertTrue(app.menuItems["Settings…"].exists)
        XCTAssertFalse(searchField.exists, "the popover closes for the menu")
        quit?.click()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 5), "Quit Hoot quits")
    }

    func testSettingsButtonOpensSettingsWindow() {
        let settingsButton = app.descendants(matching: .any)["settings-button"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 20))
        // Once the demo repositories are in: starting the demo rebuilds the popover, and a click
        // during that is lost. Pointer first, as AppKit can drop a click with no movement before it.
        XCTAssertTrue(app.descendants(matching: .any)["repo-row-track-api"].waitForExistence(timeout: 20))
        settingsButton.hover()
        settingsButton.click()
        XCTAssertTrue(app.windows["settings-window"].waitForExistence(timeout: 3))
        XCTAssertFalse(searchField.exists, "opening Settings closes the popover")
    }
}
