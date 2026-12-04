import CoreGraphics
@testable import HootFeatures
import XCTest

final class PopoverPlacementTests: XCTestCase {
    // A 1800×1169 screen with a 39pt menu bar and no Dock at the bottom.
    private let visible = CGRect(x: 0, y: 0, width: 1800, height: 1130)
    private let size = CGSize(width: 380, height: 283)

    func testCentresUnderVisibleIcon() {
        let icon = CGRect(x: 1400, y: 1130, width: 38, height: 39)
        let origin = PopoverPlacement.origin(size: size, anchor: icon, visibleFrame: visible)
        XCTAssertEqual(origin.x, icon.midX - 190)
        XCTAssertEqual(origin.y, 1130 - 283 - 4)
    }

    func testFallsBackToTopRightWithoutIcon() {
        let origin = PopoverPlacement.origin(size: size, anchor: nil, visibleFrame: visible)
        XCTAssertEqual(origin.x, 1800 - 380 - 8)
        XCTAssertEqual(origin.y, 1130 - 283 - 4)
    }

    func testKeepsPanelOnScreenNearRightEdge() {
        let icon = CGRect(x: 1780, y: 1130, width: 20, height: 39)
        let origin = PopoverPlacement.origin(size: size, anchor: icon, visibleFrame: visible)
        XCTAssertEqual(origin.x, 1800 - 380 - 8)
    }

    func testBogusAnchorAtScreenOriginStaysOnScreen() {
        // The bug found by the UI tests: a hidden icon reports (0,0,38,0), which put the panel below the screen.
        let origin = PopoverPlacement.origin(size: size, anchor: CGRect(x: 0, y: 0, width: 38, height: 0), visibleFrame: visible)
        XCTAssertGreaterThanOrEqual(origin.y, visible.minY)
        XCTAssertGreaterThanOrEqual(origin.x, visible.minX + 8)
    }

    func testHiddenStatusItemIsNotUsableAnchor() {
        let screen = CGRect(x: 0, y: 0, width: 1800, height: 1169)
        XCTAssertFalse(PopoverPlacement.isUsableAnchor(
            CGRect(x: 0, y: 0, width: 38, height: 0),
            isOnScreen: true,
            screenFrame: screen
        ))
        XCTAssertFalse(PopoverPlacement.isUsableAnchor(
            CGRect(x: 1400, y: 1130, width: 38, height: 39),
            isOnScreen: false,
            screenFrame: screen
        ))
        XCTAssertTrue(PopoverPlacement.isUsableAnchor(
            CGRect(x: 1400, y: 1130, width: 38, height: 39),
            isOnScreen: true,
            screenFrame: screen
        ))
    }
}
