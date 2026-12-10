import XCTest

/// The Overview with real fixture repositories (`-HootDemo <scenario>`, debug builds only), covering
/// the spec 5.6 states. Screenshots of each state, Light and Dark, are kept in the test results.
@MainActor
final class OverviewUITests: XCTestCase {
    private var app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        app.terminate()
    }

    private func launch(_ scenario: String, appearance: String = "light") {
        app.launchArguments = ["-HootDemo", scenario, "-HootOpenPopoverOnLaunch", "-appearance", appearance]
        app.launch()
    }

    private var popover: XCUIElement {
        app.dialogs["hoot-popover"]
    }

    private func row(_ name: String) -> XCUIElement {
        app.descendants(matching: .any)["repo-row-\(name)"].firstMatch
    }

    private var footer: XCUIElement {
        app.descendants(matching: .any)["footer"].firstMatch
    }

    private func text(_ value: String) -> XCUIElement {
        app.staticTexts[value].firstMatch
    }

    private func waitForLabel(_ element: XCUIElement, containing value: String, timeout: TimeInterval = 10) {
        let predicate = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", value, value)
        let found = expectation(for: predicate, evaluatedWith: element)
        wait(for: [found], timeout: timeout)
    }

    /// Right-clicks a row once the list has stopped reordering. Rows move while the repositories'
    /// first snapshots arrive; a click then can land on whichever row has just moved under it.
    private func rightClickWhenSettled(_ element: XCUIElement) {
        var frame = element.frame
        var stillFor = 0
        for _ in 0 ..< 50 where stillFor < 10 {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
            let now = element.frame
            stillFor = now == frame ? stillFor + 1 : 0
            frame = now
        }
        element.hover()
        element.rightClick()
    }

    // MARK: - States

    func testMixedStatesLight() {
        checkMixedStates(appearance: "light")
    }

    func testMixedStatesDark() {
        checkMixedStates(appearance: "dark")
    }

    private func checkMixedStates(appearance: String) {
        launch("mixed", appearance: appearance)
        XCTAssertTrue(row("track-api").waitForExistence(timeout: 20))
        // Rows show "Checking…" until their first status arrives.
        waitForLabel(row("track-api"), containing: "4 changed files")
        waitForLabel(row("infra"), containing: "in sync")

        // Rows read their whole state (design README).
        XCTAssertEqual(row("track-api").label, "track-api, branch main, 4 changed files, 2 commits to push")
        XCTAssertEqual(row("web-frontend").label, "web-frontend, branch feat/login-redesign, no local changes, 3 commits to pull")
        XCTAssertEqual(row("infra").label, "infra, branch main, no local changes, in sync with origin")
        XCTAssertEqual(row("old-prototype").label, "old-prototype, folder not found")
        // The failed fetch shows on its row (a remote that doesn't exist).
        waitForLabel(row("data-pipeline"), containing: "Couldn’t fetch from origin")

        // Chip counts (R4); errors only under All (R5).
        XCTAssertTrue(app.buttons["Changed, 2"].exists)
        XCTAssertTrue(app.buttons["Needs push, 3"].exists)
        XCTAssertTrue(app.buttons["Needs pull, 2"].exists)

        // Sort (R1): problems first, then changes, then push/pull, then clean. Within a tier, pinned
        // first (billing-service), then the most recently active (the demo staggers activity times).
        let order = [
            "data-pipeline",
            "old-prototype",
            "track-api",
            "design-tokens",
            "billing-service",
            "web-frontend",
            "mobile-app",
            "infra",
            "docs-site",
        ]
        let tops = order.map { row($0).frame.minY }
        XCTAssertEqual(tops, tops.sorted(), "rows in R1 order")
        attach("mixed-\(appearance)")

        // The error row expands to explain itself, with Retry and Technical details.
        row("data-pipeline").click()
        XCTAssertTrue(text("Couldn’t fetch from origin").waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Retry"].firstMatch.exists)
        XCTAssertTrue(app.buttons["Technical details"].firstMatch.exists)
        attach("error-expanded-\(appearance)")

        // The missing folder offers Locate… and Remove from Hoot….
        row("old-prototype").click()
        XCTAssertTrue(text("Folder not found").waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Remove from Hoot…"].firstMatch.exists)
        XCTAssertFalse(app.buttons["Technical details"].firstMatch.exists, "one repository expanded at a time (R7)")
        attach("missing-expanded-\(appearance)")

        // A repository with changes opens its Changes tab.
        row("track-api").click()
        XCTAssertTrue(app.descendants(matching: .any)["commit-message"].firstMatch.waitForExistence(timeout: 3))
        attach("changes-expanded-\(appearance)")
    }

    func testAllClean() {
        launch("clean")
        XCTAssertTrue(text("All repositories are up to date.").waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["Changed, 0"].exists)
        attach("clean-light")
    }

    func testNoRepositories() {
        launch("empty")
        XCTAssertTrue(text("No repositories yet").waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Add Repository…"].exists)
        XCTAssertTrue(app.buttons["Scan Folder…"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["search-field"].exists, "no search without repositories")
        attach("empty-light")
    }

    func testInitialLoadShowsChecking() {
        launch("loading", appearance: "dark")
        XCTAssertTrue(row("track-api").waitForExistence(timeout: 20))
        waitForLabel(footer, containing: "Checking 9 repositories", timeout: 3)
        XCTAssertEqual(row("track-api").value as? String, "Checking…")
        XCTAssertTrue(app.buttons["Changed"].exists, "no counts while loading")
        attach("loading-dark")
        waitForLabel(footer, containing: "Updated just now", timeout: 15)
    }

    // MARK: - Search, filters, keyboard, actions

    func testSearchAndFilterEmptyStates() {
        launch("mixed")
        let search = app.descendants(matching: .any)["search-field"]
        XCTAssertTrue(row("track-api").waitForExistence(timeout: 20))

        search.typeText("feat")
        XCTAssertTrue(row("web-frontend").waitForExistence(timeout: 2), "search matches branch names")
        XCTAssertFalse(row("track-api").exists)

        search.typeText("zzz")
        XCTAssertTrue(text("No repositories match “featzzz”").waitForExistence(timeout: 2))
        attach("no-results-light")
        app.buttons["Clear Search"].click()
        XCTAssertTrue(row("track-api").waitForExistence(timeout: 2))

        app.buttons["Needs pull, 2"].click()
        XCTAssertTrue(row("mobile-app").exists)
        XCTAssertFalse(row("data-pipeline").exists, "errors only under All (R5)")
        app.buttons["All"].click()
        XCTAssertTrue(row("data-pipeline").exists)
    }

    func testKeyboardMovesThroughRowsAndEscapeUnwinds() {
        launch("mixed")
        let search = app.descendants(matching: .any)["search-field"]
        XCTAssertTrue(row("infra").waitForExistence(timeout: 20))
        waitForLabel(row("data-pipeline"), containing: "Couldn’t fetch")

        search.typeText("i")
        search.typeKey(.escape, modifierFlags: [])
        XCTAssertEqual(search.value as? String ?? "", "", "first Esc clears the search")
        search.typeKey(.escape, modifierFlags: [])
        // Second Esc leaves the field for the first row; Return expands it.
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(text("Couldn’t fetch from origin").waitForExistence(timeout: 3), "the first row expanded")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(text("Couldn’t fetch from origin").waitForNonExistence(timeout: 3), "Esc collapses")
        XCTAssertTrue(popover.exists)
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(text("Folder not found").waitForExistence(timeout: 3), "↓ then Space expands the second row")
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(popover.waitForNonExistence(timeout: 3), "Esc finally closes the popover")
    }

    func testPullFromContextMenuReportsInFooter() {
        launch("mixed")
        XCTAssertTrue(row("web-frontend").waitForExistence(timeout: 20))
        waitForLabel(row("web-frontend"), containing: "3 commits to pull")
        rightClickWhenSettled(row("web-frontend"))
        XCTAssertTrue(app.menuItems["Fetch"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.menuItems["Reveal in Finder"].exists)
        XCTAssertTrue(app.menuItems["Remove from Hoot…"].exists)
        XCTAssertFalse(app.menuItems["Push"].isEnabled, "nothing to push")
        app.menuItems["Pull 3"].click()
        waitForLabel(footer, containing: "Pulled 3 commits into feat/login-redesign.")
        attach("pulled-light")
        XCTAssertEqual(
            row("web-frontend").label,
            "web-frontend, branch feat/login-redesign, no local changes, in sync with origin"
        )
    }

    /// billing-service is pinned in the mixed scenario: it leads the push/pull tier although it's the
    /// least recently active there (R1).
    func testPinAndUnpinFromContextMenuMoveTheRow() {
        launch("mixed")
        let (billing, web, mobile) = (row("billing-service"), row("web-frontend"), row("mobile-app"))
        XCTAssertTrue(billing.waitForExistence(timeout: 20))
        waitForLabel(billing, containing: "3 commits to push, pinned")
        waitForLabel(mobile, containing: "2 commits to pull")
        XCTAssertLessThan(billing.frame.minY, web.frame.minY)
        attach("pinned-light")

        rightClickWhenSettled(billing)
        XCTAssertTrue(app.menuItems["Unpin"].waitForExistence(timeout: 3))
        app.menuItems["Unpin"].click()
        let unpinned = expectation(for: NSPredicate(format: "NOT (label CONTAINS 'pinned')"), evaluatedWith: billing)
        wait(for: [unpinned], timeout: 3)
        XCTAssertGreaterThan(billing.frame.minY, mobile.frame.minY, "unpinned, it's the least recent in its tier")

        rightClickWhenSettled(mobile)
        XCTAssertTrue(app.menuItems["Pin to Top"].waitForExistence(timeout: 3))
        app.menuItems["Pin to Top"].click()
        waitForLabel(mobile, containing: "pinned")
        XCTAssertLessThan(mobile.frame.minY, web.frame.minY)
    }

    private func attach(_ name: String) {
        // No app.activate(): activating takes key status from the panel, which closes it like a menu.
        // The panel floats at menu level, so it's already in front.
        let attachment = XCTAttachment(screenshot: popover.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
