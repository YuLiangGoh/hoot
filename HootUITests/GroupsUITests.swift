import XCTest

/// Groups in the popover (Phase 10), with the `groups` demo: Work (open), Personal (collapsed,
/// holding design-tokens and docs-site), and the rest under Other.
@MainActor
final class GroupsUITests: XCTestCase {
    private var app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        app.terminate()
    }

    private func launch(appearance: String = "light") {
        app.launchArguments = ["-HootDemo", "groups", "-HootOpenPopoverOnLaunch", "-appearance", appearance]
        app.launch()
    }

    private var popover: XCUIElement {
        app.dialogs["hoot-popover"]
    }

    private func row(_ name: String) -> XCUIElement {
        app.descendants(matching: .any)["repo-row-\(name)"].firstMatch
    }

    private func header(_ name: String) -> XCUIElement {
        app.descendants(matching: .any)["group-header-\(name)"].firstMatch
    }

    private func waitForLabel(_ element: XCUIElement, containing value: String, timeout: TimeInterval = 10) {
        let predicate = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", value, value)
        wait(for: [expectation(for: predicate, evaluatedWith: element)], timeout: timeout)
    }

    private func waitForAbsence(_ element: XCUIElement, timeout: TimeInterval = 3) {
        wait(for: [expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: element)], timeout: timeout)
    }

    /// Hovers first: a click synthesised right after the list moves can be dropped.
    private func tap(_ element: XCUIElement) {
        element.hover()
        element.click()
    }

    func testGroupsCollapseAndExpandLight() {
        checkCollapseAndExpand(appearance: "light")
    }

    func testGroupsCollapseAndExpandDark() {
        checkCollapseAndExpand(appearance: "dark")
    }

    private func checkCollapseAndExpand(appearance: String) {
        launch(appearance: appearance)
        XCTAssertTrue(row("track-api").waitForExistence(timeout: 20))
        let (work, personal, other) = (header("Work"), header("Personal"), header("other"))
        XCTAssertTrue(work.exists)
        XCTAssertTrue(other.exists)
        // Collapsed, Personal says what it hides instead of showing its rows.
        waitForLabel(personal, containing: "1 with changes")
        XCTAssertFalse(row("design-tokens").exists)
        XCTAssertLessThan(work.frame.maxY, row("track-api").frame.minY)
        XCTAssertLessThan(personal.frame.maxY, other.frame.minY)
        XCTAssertLessThan(other.frame.maxY, row("infra").frame.minY)
        attach("groups-\(appearance)")

        tap(personal)
        XCTAssertTrue(row("design-tokens").waitForExistence(timeout: 3))
        XCTAssertLessThan(personal.frame.maxY, row("design-tokens").frame.minY)
        tap(work)
        waitForAbsence(row("track-api"))
        attach("groups-toggled-\(appearance)")
    }

    func testSearchFindsRowsInCollapsedGroups() {
        launch()
        XCTAssertTrue(row("track-api").waitForExistence(timeout: 20))
        XCTAssertFalse(row("docs-site").exists)
        let search = app.descendants(matching: .any)["search-field"]
        search.typeText("docs")
        XCTAssertTrue(row("docs-site").waitForExistence(timeout: 3), "collapsed groups open while searching")
        XCTAssertFalse(header("Work").exists, "groups without matches are left out")
        search.typeKey(.escape, modifierFlags: [])
        waitForAbsence(row("docs-site"))
    }

    func testMoveToGroupFromContextMenu() {
        launch()
        let infra = row("infra")
        XCTAssertTrue(infra.waitForExistence(timeout: 20))
        waitForLabel(infra, containing: "in sync")
        XCTAssertGreaterThan(infra.frame.minY, header("other").frame.maxY)

        infra.rightClick()
        let move = app.menuItems["Move to Group"]
        XCTAssertTrue(move.waitForExistence(timeout: 3))
        move.hover()
        let target = move.menuItems["Work"]
        XCTAssertTrue(target.waitForExistence(timeout: 3))
        target.click()

        let moved = expectation(
            for: NSPredicate { _, _ in infra.frame.minY < self.header("Personal").frame.minY },
            evaluatedWith: nil
        )
        wait(for: [moved], timeout: 3)
        XCTAssertGreaterThan(infra.frame.minY, header("Work").frame.maxY)
    }

    private func attach(_ name: String) {
        // No app.activate(): activating takes key status from the panel, which closes it like a menu.
        let attachment = XCTAttachment(screenshot: popover.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
