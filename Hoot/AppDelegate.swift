import AppKit
import Carbon.HIToolbox
import HootCore
import HootFeatures
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let hostKind = MenuBarHostKind.current()
    private(set) lazy var popoverModel = PopoverModel(hostKind: hostKind) { [weak self] in
        self?.showSettings()
    }

    private var panelHost: PanelMenuBarHost?
    private var hotKey: GlobalHotKey?
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_: Notification) {
        if hostKind == .panel {
            panelHost = PanelMenuBarHost(model: popoverModel)
        }
        // ⌥⌘G toggles the popover (spec 8.4). Phase 7 makes this configurable.
        hotKey = GlobalHotKey(keyCode: UInt32(kVK_ANSI_G), modifiers: UInt32(cmdKey | optionKey)) { [weak self] in
            self?.togglePopover()
        }
        popoverModel.refresh()
    }

    func togglePopover() {
        switch hostKind {
        case .panel:
            panelHost?.toggle()
        case .extra:
            // MenuBarExtra has no public API to open it. The only route is to find the
            // status bar button SwiftUI created and click it. Spike A records whether this holds up.
            MenuBarExtraOpener.toggle()
        }
    }

    /// Opens Settings as a plain window we own.
    ///
    /// The SwiftUI `Settings` scene can't be opened reliably from an accessory (menu-bar-only) app:
    /// `showSettingsWindow:` stopped working in macOS 14, and `openSettings` needs macOS 14
    /// and a SwiftUI scene context. Owning the window works the same on every version.
    func showSettings() {
        panelHost?.close()
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsPlaceholderView()))
            window.title = "Hoot Settings"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}
