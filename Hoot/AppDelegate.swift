import AppKit
import Carbon.HIToolbox
import HootDesign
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
    private var galleryWindow: NSWindow?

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
        #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-HootDesignGallery") {
                showDesignGallery()
            }
        #endif
    }

    #if DEBUG
        /// Every design-system component in Light and Dark, to compare with doc/Hoot/components/*/preview.html.
        func showDesignGallery() {
            if galleryWindow == nil {
                let window = NSWindow(contentViewController: NSHostingController(rootView: HootGallery()))
                window.title = "Hoot Design Gallery"
                window.identifier = NSUserInterfaceItemIdentifier("design-gallery")
                window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
                window.isReleasedWhenClosed = false
                window.setContentSize(NSSize(width: GallerySectionView.width, height: 900))
                window.center()
                galleryWindow = window
            }
            NSApp.activate()
            galleryWindow?.makeKeyAndOrderFront(nil)
        }
    #endif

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
