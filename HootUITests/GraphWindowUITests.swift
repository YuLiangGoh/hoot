import XCTest

/// Full graph window UI tests (Phase 19): opening from History and context menu, search,
/// keyboard navigation, commit detail, and the 20k-commit `graph` demo scenario.
@MainActor
final class GraphWindowUITests: XCTestCase {
    private var app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        app.terminate()
    }

    func testOpenFromHistorySearchNavigateAndClose() {
        launch(scenario: "mixed", appearance: "light")

        // Expand docs-site and switch to History tab
        let row = element("repo-row-docs-site")
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        waitUntilStill(row)
        tap(row)
        XCTAssertTrue(app.buttons["History"].waitForExistence(timeout: 5))
        tap(app.buttons["History"])

        // Click "Open Full Graph"
        let openGraph = element("open-full-graph")
        XCTAssertTrue(openGraph.waitForExistence(timeout: 5))
        tap(openGraph)

        // Graph window opens with sidebar, list and commit detail
        let graphRoot = element("graph-window-root")
        XCTAssertTrue(graphRoot.waitForExistence(timeout: 10))
        XCTAssertTrue(element("graph-sidebar").waitForExistence(timeout: 5))
        XCTAssertTrue(element("graph-list").waitForExistence(timeout: 5))
        XCTAssertTrue(element("graph-commit-detail").waitForExistence(timeout: 10))

        // Search via ⌘F
        app.typeKey("f", modifierFlags: .command)
        let searchField = element("graph-search-field")
        XCTAssertTrue(searchField.waitForExistence(timeout: 5))
        tap(searchField)
        searchField.typeText("search")
        XCTAssertTrue(element("graph-search-count").waitForExistence(timeout: 5))
        attach("graph-window-search-light")

        // Clear search with Esc
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(element("graph-search-count").waitForNonExistence(timeout: 5))

        // Navigate down with ↓ and close with ⌘W
        app.typeKey(.downArrow, modifierFlags: [])
        attach("graph-window-mixed-light")
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(graphRoot.waitForNonExistence(timeout: 5))
    }

    func testOpenFromContextMenuOnLargeGraphDemoDark() {
        launch(scenario: "graph", appearance: "dark")

        let row = element("repo-row-monorepo-graph")
        XCTAssertTrue(row.waitForExistence(timeout: 25))
        waitUntilStill(row)

        // Open Full Graph from the repository context menu
        row.hover()
        row.rightClick()
        let menuItem = app.menuItems["Open Full Graph"].firstMatch
        XCTAssertTrue(menuItem.waitForExistence(timeout: 5))
        menuItem.click()

        // First page of the 20,000-commit repo loads quickly with HEAD selected
        let graphRoot = element("graph-window-root")
        XCTAssertTrue(graphRoot.waitForExistence(timeout: 10))
        XCTAssertTrue(element("graph-commit-detail").waitForExistence(timeout: 10))
        attach("graph-window-20k-dark")
    }

    // MARK: - Helpers

    private func launch(scenario: String, appearance: String) {
        app.launchArguments = [
            "-HootDemo", scenario,
            "-HootOpenPopoverOnLaunch",
            "-HootDefaultsSuite", "io.github.yulianggoh.hoot.uitests.graph.\(UUID().uuidString)",
            "-appearance", appearance,
        ]
        app.launch()
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func tap(_ target: XCUIElement) {
        target.hover()
        target.click()
    }

    private func waitUntilStill(_ target: XCUIElement, timeout: TimeInterval = 5) {
        let deadline = Date().addingTimeInterval(timeout)
        var last = target.frame
        var settled = 0
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 0.15)
            let current = target.frame
            if current == last, !current.isEmpty {
                settled += 1
                if settled >= 2 {
                    return
                }
            } else {
                settled = 0
                last = current
            }
        }
    }

    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
