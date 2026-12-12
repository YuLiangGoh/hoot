import AppKit
import HootCore
@testable import HootFeatures
import XCTest

/// The real Settings window placed low on the screen, then Commit Messages growing with Claude's key
/// section (seen 2026-12-12 on a laptop): the window stays on screen, the pane's top stays under the
/// toolbar, and what doesn't fit scrolls.
@MainActor
final class SettingsWindowLayoutTests: XCTestCase {
    private struct NoProvider: CommitMessageProvider {
        var byteBudget: Int {
            0
        }

        func suggest(_: CommitMessagePrompt) async throws(CommitMessageError) -> CommitMessageSuggestion {
            throw .cancelled
        }
    }

    /// Runs the loop, with the layout and display passes a test process doesn't get on its own.
    private func spin(_ seconds: TimeInterval, _ window: NSWindow) {
        let end = Date(timeIntervalSinceNow: seconds)
        while Date() < end {
            window.layoutIfNeeded()
            window.displayIfNeeded()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        }
    }

    func testAPaneThatGrowsNearTheDockStaysOnScreen() throws {
        let screen = try XCTUnwrap(NSScreen.main, "needs a screen")
        let visible = screen.visibleFrame
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "hoot-settings-layout-\(UUID().uuidString)"))
        let settings = AppSettings(defaults: defaults)
        settings.commitMessageProvider = .onDevice
        let model = PopoverModel(store: nil, launcher: .inert)
        let service = CommitMessageService(kind: .onDevice, keys: InMemoryTokenStore(), onDevice: NoProvider())
        model.commitMessages = service
        let window = SettingsWindow.make(
            model: model,
            settings: settings,
            loginItem: InMemoryLoginItem(),
            updates: UpdateChecker(currentVersion: "0.0.0", defaults: defaults, fetchLatest: { nil }),
            notifications: FixedNotificationPermissions()
        )
        defer { window.close() }
        window.orderFrontRegardless()
        SettingsWindow.show(.commitMessages, in: window)
        spin(0.6, window)

        // Just above the Dock, so the pane can only grow by pushing the window down.
        window.setFrameOrigin(NSPoint(x: visible.midX - SettingsWindow.width / 2, y: visible.minY + 20))
        service.kind = .claude
        settings.commitMessageProvider = .claude
        // The pane reports its new height itself; AppKit doesn't pass it on while the window is open.
        spin(1.3, window)

        XCTAssertGreaterThanOrEqual(window.frame.minY, visible.minY - 1, "the window stays above the Dock")
        XCTAssertLessThanOrEqual(window.frame.maxY, visible.maxY + 1, "and below the menu bar")
        // The pane showing is the last one added.
        let content = try XCTUnwrap(window.contentViewController?.view)
        let pane = try XCTUnwrap(content.subviews.last)
        XCTAssertEqual(pane.frame.maxY, content.bounds.height, accuracy: 1, "the pane's top meets the toolbar, not under it")
        XCTAssertGreaterThanOrEqual(pane.frame.minY, -1, "the pane ends at the window's bottom")
        if let scroll = pane as? NSScrollView, let document = scroll.documentView,
           document.frame.height > scroll.frame.height + 1
        {
            XCTAssertEqual(scroll.contentView.bounds.minY, 0, accuracy: 1, "starts at the top; the rest scrolls")
        }
        try snapshot(window, "settings-tall-pane.png")
    }

    /// With room, a pane shows whole and nothing scrolls.
    func testAPaneThatFitsShowsWhole() throws {
        let screen = try XCTUnwrap(NSScreen.main, "needs a screen")
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "hoot-settings-layout-\(UUID().uuidString)"))
        let settings = AppSettings(defaults: defaults)
        settings.commitMessageProvider = .off
        let model = PopoverModel(store: nil, launcher: .inert)
        model.commitMessages = CommitMessageService(kind: .off, keys: InMemoryTokenStore(), onDevice: NoProvider())
        let window = SettingsWindow.make(
            model: model,
            settings: settings,
            loginItem: InMemoryLoginItem(),
            updates: UpdateChecker(currentVersion: "0.0.0", defaults: defaults, fetchLatest: { nil }),
            notifications: FixedNotificationPermissions()
        )
        defer { window.close() }
        window.setFrameTopLeftPoint(NSPoint(x: screen.visibleFrame.midX - SettingsWindow.width / 2, y: screen.visibleFrame.maxY))
        window.orderFrontRegardless()
        SettingsWindow.show(.commitMessages, in: window)
        spin(1, window)

        let content = try XCTUnwrap(window.contentViewController?.view)
        let pane = try XCTUnwrap(content.subviews.last as? NSScrollView)
        XCTAssertEqual(pane.frame.height, try XCTUnwrap(pane.documentView).frame.height, accuracy: 1, "nothing to scroll")
        XCTAssertEqual(content.bounds.height, pane.frame.height, accuracy: 1, "the window fits the pane")
    }

    /// On a screen too short for the pane, it scrolls inside the window and nothing overlaps.
    func testAPaneTallerThanTheScreenScrolls() throws {
        SettingsWindow.contentHeightLimit = 300
        defer { SettingsWindow.contentHeightLimit = nil }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "hoot-settings-layout-\(UUID().uuidString)"))
        let settings = AppSettings(defaults: defaults)
        settings.commitMessageProvider = .claude
        let model = PopoverModel(store: nil, launcher: .inert)
        model.commitMessages = CommitMessageService(kind: .claude, keys: InMemoryTokenStore(), onDevice: NoProvider())
        let window = SettingsWindow.make(
            model: model,
            settings: settings,
            loginItem: InMemoryLoginItem(),
            updates: UpdateChecker(currentVersion: "0.0.0", defaults: defaults, fetchLatest: { nil }),
            notifications: FixedNotificationPermissions()
        )
        defer { window.close() }
        window.orderFrontRegardless()
        SettingsWindow.show(.commitMessages, in: window)
        spin(1, window)
        try snapshot(window, "settings-short-screen-top.png")

        let content = try XCTUnwrap(window.contentViewController?.view)
        let scroll = try XCTUnwrap(content.subviews.last as? NSScrollView)
        let document = try XCTUnwrap(scroll.documentView)
        let pane = try XCTUnwrap(document.subviews.first)
        XCTAssertEqual(scroll.frame.height, 300, accuracy: 1)
        XCTAssertEqual(scroll.frame.maxY, content.bounds.height, accuracy: 1)
        XCTAssertGreaterThan(document.frame.height, 400, "the whole pane is in the scroll view")
        XCTAssertEqual(pane.frame.height, document.frame.height, accuracy: 1, "the pane isn't squeezed into the window")
        XCTAssertEqual(scroll.contentView.bounds.minY, 0, accuracy: 1, "starts at the top")

        // A trackpad or mouse wheel over the pane's middle scrolls it to the end.
        let middle = scroll.convert(NSPoint(x: scroll.bounds.midX, y: scroll.bounds.midY), to: nil)
        for _ in 0 ..< 40 {
            try wheel(down: 40, at: middle, in: window)
        }
        spin(0.5, window)
        XCTAssertEqual(scroll.contentView.bounds.maxY, document.frame.height, accuracy: 1)
        try snapshot(window, "settings-short-screen-bottom.png")
    }

    /// Sends a scroll-wheel event as a trackpad would, `pixels` towards the end of the content.
    private func wheel(down pixels: Int32, at point: NSPoint, in window: NSWindow) throws {
        let cgEvent = try XCTUnwrap(CGEvent(
            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -pixels, wheel2: 0, wheel3: 0
        ))
        let screenPoint = window.convertPoint(toScreen: point)
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        cgEvent.location = CGPoint(x: screenPoint.x, y: mainHeight - screenPoint.y)
        let event = try XCTUnwrap(NSEvent(cgEvent: cgEvent))
        // As AppKit does: the event goes to the view under the pointer.
        let frameView = try XCTUnwrap(window.contentView?.superview)
        let target = try XCTUnwrap(frameView.hitTest(frameView.convert(point, from: nil)))
        target.scrollWheel(with: event)
    }

    private func snapshot(_ window: NSWindow, _ name: String) throws {
        guard let dir = ProcessInfo.processInfo.environment["HOOT_SNAPSHOT_DIR"] else { return }
        let view = try XCTUnwrap(window.contentView?.superview)
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
    }
}
