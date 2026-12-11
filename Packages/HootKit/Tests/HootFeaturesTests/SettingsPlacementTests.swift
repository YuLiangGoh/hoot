import CoreGraphics
@testable import HootFeatures
import XCTest

final class SettingsPlacementTests: XCTestCase {
    /// Built-in display at the origin, a second display to its right.
    private let laptop = CGRect(x: 0, y: 0, width: 1512, height: 944)
    private let external = CGRect(x: 1512, y: 0, width: 2560, height: 1415)

    func testStaysWhereItIsOnTheDisplayInUse() {
        let window = CGRect(x: 2000, y: 300, width: 520, height: 600)
        XCTAssertNil(SettingsPlacement.frame(for: window, in: external), "left where the person put it")
    }

    func testMovesToTheDisplayInUse() throws {
        let window = CGRect(x: 496, y: 200, width: 520, height: 600)
        let moved = try XCTUnwrap(SettingsPlacement.frame(for: window, in: external))
        XCTAssertTrue(external.contains(moved))
        XCTAssertEqual(moved.midX, external.midX, accuracy: 1, "centred across")
        XCTAssertGreaterThan(moved.midY, external.midY, "a little above the middle, as center() does")
        XCTAssertEqual(moved.size, window.size)
    }

    func testMovesBackFromAWindowHalfOffTheDisplay() {
        let window = CGRect(x: 1300, y: 200, width: 520, height: 600)
        XCTAssertNotNil(SettingsPlacement.frame(for: window, in: laptop), "partly on another display")
    }

    func testTitleBarStaysOnATooShortDisplay() throws {
        let short = CGRect(x: 0, y: 0, width: 1280, height: 500)
        let moved = try XCTUnwrap(SettingsPlacement.frame(for: CGRect(x: 3000, y: 0, width: 520, height: 700), in: short))
        XCTAssertEqual(moved.maxY, short.maxY, "the top, where the title bar is, stays on screen")
    }
}
