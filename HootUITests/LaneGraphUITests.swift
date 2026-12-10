import XCTest

/// The lane graph in History (Phase 16), on the `mixed` demo: docs-site has a merge of
/// feature/search, and mobile-app has diverged from its upstream (1 commit to push, 2 incoming).
/// The graph itself is decorative to VoiceOver, so these check what the rows say and where the
/// rows that aren't commits sit; the attached screenshots show the lines.
@MainActor
final class LaneGraphUITests: XCTestCase {
    private var app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        app.terminate()
    }

    func testMergeLight() {
        merge(appearance: "light")
    }

    func testMergeDark() {
        merge(appearance: "dark")
    }

    /// The merge row says it's a merge; the commit it brought in and the others don't.
    private func merge(appearance: String) {
        launch(appearance: appearance)
        openHistory("docs-site", summary: "In sync")
        let texts = rowTexts()
        XCTAssertEqual(texts.count, 4, "\(texts)")
        XCTAssertTrue(texts[0].hasPrefix("Merge branch 'feature/search', merge commit, by "), texts[0])
        XCTAssertEqual(texts.filter { $0.contains("merge commit") }.count, 1, "\(texts)")
        XCTAssertTrue(texts.contains { $0.hasPrefix("Document search, by ") }, "\(texts)")
        XCTAssertTrue(texts[3].hasPrefix("Initial commit"), "the root commit is last")
        attach("graph-merge-\(appearance)")
    }

    func testDivergedBranchShowsBothSidesLight() {
        diverged(appearance: "light")
    }

    func testDivergedBranchShowsBothSidesDark() {
        diverged(appearance: "dark")
    }

    /// The unpushed commit, then the incoming ones, then the marker and the commit both share. The
    /// marker and the incoming header start where the commits' subjects do, beside the graph.
    private func diverged(appearance: String) {
        launch(appearance: appearance)
        openHistory("mobile-app", summary: "1 commit to push")
        let incoming = element("history-incoming")
        XCTAssertTrue(incoming.waitForExistence(timeout: 10))
        let rows = commitRows()
        let texts = rowTexts()
        XCTAssertEqual(texts.count, 4, "\(texts)")
        XCTAssertTrue(texts[0].hasPrefix("Local change 1"), texts[0])
        XCTAssertTrue(texts[1].hasPrefix("Teammate change 2"), texts[1])
        XCTAssertTrue(texts[2].hasPrefix("Teammate change 1"), texts[2])
        XCTAssertTrue(texts[3].hasPrefix("Initial commit"), texts[3])

        let marker = element("upstream-marker")
        XCTAssertTrue(marker.exists)
        XCTAssertLessThan(rows[0].frame.maxY, incoming.frame.minY + 1)
        XCTAssertLessThan(incoming.frame.maxY, marker.frame.minY + 1)
        XCTAssertLessThan(marker.frame.maxY, rows[3].frame.minY + 1)
        // The incoming block is as wide as the commit rows, so its nodes sit in the same lanes.
        XCTAssertEqual(incoming.frame.minX, rows[0].frame.minX, accuracy: 1)
        XCTAssertEqual(incoming.frame.maxX, rows[0].frame.maxX, accuracy: 1)
        // Two lanes (8 + 10 pt) and the gap before the subject: the marker's pill starts past them.
        XCTAssertGreaterThan(marker.frame.minX, rows[3].frame.minX + 6 + 18)
        attach("graph-diverged-\(appearance)")
    }

    // MARK: - Helpers

    private func launch(appearance: String) {
        app.launchArguments = ["-HootDemo", "mixed", "-HootOpenPopoverOnLaunch", "-appearance", appearance]
        app.launch()
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func openHistory(_ name: String, summary: String) {
        let row = element("repo-row-\(name)")
        XCTAssertTrue(row.waitForExistence(timeout: 20), name)
        waitUntilStill(row)
        tap(row)
        waitUntilStill(row)
        XCTAssertTrue(app.buttons["History"].waitForExistence(timeout: 5))
        tap(app.buttons["History"])
        XCTAssertTrue(element("commit-list").waitForExistence(timeout: 5))
        waitForLabel(element("history-summary"), containing: summary)
        waitUntilStill(element("commit-list"))
    }

    /// History's commit rows, top to bottom. (The query lists the incoming block's rows after the
    /// others, since they're in a container of their own.)
    private func commitRows() -> [XCUIElement] {
        let query = element("commit-list").descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'commit-row-'"))
        return (0 ..< query.count).map { query.element(boundBy: $0) }.sorted { $0.frame.minY < $1.frame.minY }
    }

    /// What VoiceOver reads for each History row, top to bottom.
    private func rowTexts() -> [String] {
        commitRows().map { row in
            row.label.isEmpty ? (row.value as? String ?? "") : row.label
        }
    }

    private func waitForLabel(_ element: XCUIElement, containing value: String, timeout: TimeInterval = 15) {
        let predicate = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", value, value)
        wait(for: [expectation(for: predicate, evaluatedWith: element)], timeout: timeout)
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

    /// Points at the element, then clicks: a click synthesized right after a scroll is dropped by AppKit.
    private func tap(_ element: XCUIElement) {
        element.hover()
        element.click()
    }

    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.dialogs["hoot-popover"].screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
