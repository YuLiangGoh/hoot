import XCTest

/// The README's pictures of the side panel: the popover with track-api expanded and
/// `src/routes/user.ts`'s diff beside it, and docs-site's History with a commit's detail beside it
/// (Phase 12), in Light and Dark. Attached to the test results as "side-panel-light", "commit-detail-dark"
/// and so on; not a check of anything.
@MainActor
final class ScreenshotUITests: XCTestCase {
    private var app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        app.terminate()
    }

    func testSidePanelLight() throws {
        try capture(appearance: "light")
    }

    func testSidePanelDark() throws {
        try capture(appearance: "dark")
    }

    func testCommitDetailLight() throws {
        try captureCommit(appearance: "light")
    }

    func testCommitDetailDark() throws {
        try captureCommit(appearance: "dark")
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func tap(_ element: XCUIElement) {
        element.hover()
        element.click()
    }

    private func launch(appearance: String) {
        app.launchArguments = [
            "-HootDemo", "mixed", "-HootOpenPopoverOnLaunch", "-HootScreenshotBackdrop", "-appearance", appearance,
            "-HootDefaultsSuite", "io.github.yulianggoh.hoot.uitests.screenshots",
        ]
        app.launch()
    }

    private func captureCommit(appearance: String) throws {
        launch(appearance: appearance)
        let docs = element("repo-row-docs-site")
        XCTAssertTrue(docs.waitForExistence(timeout: 20))
        wait(for: [expectation(for: NSPredicate(format: "label CONTAINS 'in sync'"), evaluatedWith: docs)], timeout: 20)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
        tap(docs)
        XCTAssertTrue(app.buttons["History"].waitForExistence(timeout: 5))
        tap(app.buttons["History"])
        let commit = element("commit-list").descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Rename' OR value BEGINSWITH 'Rename'")).firstMatch
        XCTAssertTrue(commit.waitForExistence(timeout: 5))
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
        tap(commit)
        XCTAssertTrue(element("commit-subject").waitForExistence(timeout: 5))
        element("commit-panel").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.97)).hover()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
        try attachPanels(named: "commit-detail-\(appearance)")
    }

    private func capture(appearance: String) throws {
        launch(appearance: appearance)
        let trackAPI = element("repo-row-track-api")
        XCTAssertTrue(trackAPI.waitForExistence(timeout: 20))
        let settled = NSPredicate(format: "label CONTAINS '4 changed files'")
        wait(for: [expectation(for: settled, evaluatedWith: trackAPI)], timeout: 20)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
        tap(trackAPI)
        let file = element("file-row-src/routes/user.ts")
        XCTAssertTrue(file.waitForExistence(timeout: 5))
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
        tap(file)
        XCTAssertTrue(element("diff-lines").waitForExistence(timeout: 5))
        // The pointer off both panels, so no row shows its hover, and the open animation done.
        element("diff-panel").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.97)).hover()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
        try attachPanels(named: "side-panel-\(appearance)")
    }

    private func attachPanels(named name: String) throws {
        // Both panels with a margin of the backdrop, which covers the menu bar too.
        let screenFrame = try XCTUnwrap(NSScreen.main).frame
        let frame = element("hoot-side-panel").frame.union(element("hoot-popover").frame).insetBy(dx: -32, dy: -32)
            .intersection(CGRect(origin: .zero, size: screenFrame.size))
        let image = try XCTUnwrap(XCUIScreen.main.screenshot().image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let scale = CGFloat(image.width) / screenFrame.width
        let crop = CGRect(x: frame.minX * scale, y: frame.minY * scale, width: frame.width * scale, height: frame.height * scale)
        let cropped = try XCTUnwrap(image.cropping(to: crop.integral))
        let attachment = XCTAttachment(image: NSImage(cgImage: cropped, size: frame.size))
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
