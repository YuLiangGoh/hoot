import XCTest

/// Opens the debug design gallery in the real app: components render with real AppKit controls
/// (spinners, focus) and expose the VoiceOver labels the design asks for.
/// Window screenshots are kept in the test results for review.
@MainActor
final class DesignGalleryUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testGalleryShowsComponentsWithAccessibleLabels() {
        let app = XCUIApplication()
        app.launchArguments = ["-HootDesignGallery"]
        app.launch()
        defer { app.terminate() }

        let window = app.windows["design-gallery"]
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        attachScreenshot(of: window, name: "gallery-top")

        // Buttons and chips are real buttons with their titles.
        XCTAssertTrue(window.buttons["Commit & Push"].firstMatch.exists)
        XCTAssertTrue(window.buttons["Changed, 2"].firstMatch.exists)
        // An icon-only button is named by its label.
        XCTAssertTrue(window.buttons["Settings"].firstMatch.exists)

        // A repository row is one element that reads the whole state.
        let row = window.descendants(matching: .any)["track-api, branch main, 4 changed files, 2 commits to push"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 2))

        // File rows: checkboxes are named for the file they include.
        XCTAssertTrue(window.checkBoxes["Include src/routes/user.ts in commit"].firstMatch.exists)

        let scrollView = window.scrollViews.firstMatch
        for page in 1 ... 4 {
            scrollView.scroll(byDeltaX: 0, deltaY: -700)
            attachScreenshot(of: window, name: "gallery-\(page)")
        }
    }

    private func attachScreenshot(of element: XCUIElement, name: String) {
        // A menu-bar-only app's window can open behind other apps; bring it forward first.
        XCUIApplication().activate()
        let attachment = XCTAttachment(screenshot: element.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
