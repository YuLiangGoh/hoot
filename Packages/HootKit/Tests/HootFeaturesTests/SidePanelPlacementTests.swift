import CoreGraphics
@testable import HootFeatures
import XCTest

final class SidePanelPlacementTests: XCTestCase {
    /// A 1800×1169 screen with a 39pt menu bar.
    private let visible = CGRect(x: 0, y: 0, width: 1800, height: 1130)

    private func popover(x: CGFloat, height: CGFloat = 600) -> CGRect {
        CGRect(x: x, y: 1130 - 4 - height, width: 380, height: height)
    }

    func testOpensLeftOfAPopoverOnTheRight() {
        let popover = popover(x: 1300)
        let frame = SidePanelPlacement.frame(beside: popover, visibleFrame: visible)
        XCTAssertEqual(frame, CGRect(x: 1300 - 8 - 560, y: popover.minY, width: 560, height: 600))
    }

    func testOpensRightOfAPopoverOnTheLeft() {
        let popover = popover(x: 100)
        let frame = SidePanelPlacement.frame(beside: popover, visibleFrame: visible)
        XCTAssertEqual(frame, CGRect(x: 100 + 380 + 8, y: popover.minY, width: 560, height: 600))
    }

    func testTopEdgesLevelAndSameHeight() {
        let short = popover(x: 1300, height: 283)
        let frame = SidePanelPlacement.frame(beside: short, visibleFrame: visible)
        XCTAssertEqual(frame.maxY, short.maxY)
        XCTAssertEqual(frame.height, 283)
    }

    func testNarrowsToTheRoomThereIs() {
        // 480 points to the left of the popover, minus the gap and the screen margin.
        let popover = popover(x: 480)
        let frame = SidePanelPlacement.frame(beside: popover, visibleFrame: CGRect(x: 0, y: 0, width: 1000, height: 1130))
        XCTAssertEqual(frame.width, 480 - 8 - 8)
        XCTAssertEqual(frame.minX, 8)
    }

    func testGoesOverThePopoverWhenNeitherSideFits() {
        let screen = CGRect(x: 0, y: 0, width: 900, height: 700)
        let popover = CGRect(x: 300, y: 100, width: 380, height: 590)
        let frame = SidePanelPlacement.frame(beside: popover, visibleFrame: screen)
        XCTAssertEqual(frame.width, 560)
        XCTAssertEqual(frame.maxX, popover.maxX, "over the popover, right edges level")
        XCTAssertGreaterThanOrEqual(frame.minX, 8)
    }

    func testStaysOnATinyScreen() {
        let screen = CGRect(x: 0, y: 0, width: 500, height: 700)
        let popover = CGRect(x: 112, y: 100, width: 380, height: 590)
        let frame = SidePanelPlacement.frame(beside: popover, visibleFrame: screen)
        XCTAssertEqual(frame.width, 500 - 16)
        XCTAssertEqual(frame.minX, 8)
    }

    func testSecondScreenToTheLeft() {
        // Screens left of the main one have negative x.
        let screen = CGRect(x: -1440, y: 0, width: 1440, height: 875)
        let popover = CGRect(x: -500, y: 300, width: 380, height: 571)
        let frame = SidePanelPlacement.frame(beside: popover, visibleFrame: screen)
        XCTAssertEqual(frame.minX, -500 - 8 - 560)
    }
}
