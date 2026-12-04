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
    }
}
