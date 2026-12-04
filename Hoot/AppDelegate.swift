import AppKit
import Carbon.HIToolbox
import HootFeatures
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) lazy var popoverModel = PopoverModel { [weak self] in
        self?.showSettings()
    }

    private var panelHost: PanelMenuBarHost?
    private var hotKey: GlobalHotKey?
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_: Notification) {
        panelHost = PanelMenuBarHost(model: popoverModel)
        // ⌥⌘G toggles the popover (spec 8.4). Phase 7 makes this configurable.
        hotKey = GlobalHotKey(keyCode: UInt32(kVK_ANSI_G), modifiers: UInt32(cmdKey | optionKey)) { [weak self] in
            self?.panelHost?.toggle()
        }
        popoverModel.refresh()
        // UI tests launch with this argument to start with the popover open.
        if ProcessInfo.processInfo.arguments.contains("-HootOpenPopoverOnLaunch") {
            panelHost?.open()
        }
    }

    /// Opens Settings as a plain window we own.
    ///
    /// Opening the SwiftUI `Settings` scene from AppKit code in a menu-bar-only app is unreliable
    /// (`openSettings` needs a SwiftUI view context), so Hoot owns the window instead.
    func showSettings() {
        panelHost?.close()
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsPlaceholderView()))
            window.title = "Hoot Settings"
            window.identifier = NSUserInterfaceItemIdentifier("settings-window")
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}
