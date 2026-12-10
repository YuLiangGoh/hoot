import SwiftUI

@main
struct HootApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // The popover and Settings are AppKit-hosted (see PanelMenuBarHost and AppDelegate),
        // so the app declares no SwiftUI windows. A scene is still required; this one never shows.
        Settings {
            EmptyView()
        }
        .commands {
            // When a graph window is open Hoot switches to `.regular` and exposes its top menu bar.
            // Rebind Settings… (⌘,) to our AppKit Settings window and provide File → Close Window (⌘W).
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    appDelegate.showSettings()
                }
                .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(replacing: .saveItem) {
                Button("Close Window") {
                    NSApp.keyWindow?.performClose(nil)
                }
                .keyboardShortcut("w", modifiers: .command)
            }
        }
    }
}
