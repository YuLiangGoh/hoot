import AppKit

/// Workaround for Spike A, option "extra".
///
/// `MenuBarExtra` has no public API to open or close it from code. SwiftUI puts its
/// `NSStatusItem` button in an `NSStatusBarWindow`; clicking that button toggles the window.
/// This relies on private view-hierarchy details and may break in any macOS release,
/// which is one of the main arguments against the `MenuBarExtra` host.
@MainActor
enum MenuBarExtraOpener {
    static func toggle() {
        let statusBarWindow = NSApp.windows.first { String(describing: type(of: $0)) == "NSStatusBarWindow" }
        guard let button = statusBarWindow?.contentView?.firstDescendant(ofType: NSStatusBarButton.self) else {
            NSLog("Hoot: MenuBarExtraOpener could not find the status bar button")
            return
        }
        button.performClick(nil)
    }
}

private extension NSView {
    func firstDescendant<T: NSView>(ofType type: T.Type) -> T? {
        if let match = self as? T {
            return match
        }
        for subview in subviews {
            if let match = subview.firstDescendant(ofType: type) {
                return match
            }
        }
        return nil
    }
}
