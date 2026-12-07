#if DEBUG
    import AppKit
    import SwiftUI

    /// `-HootScreenshotBackdrop`: a soft gradient over the desktop, the menu bar and every other app's windows, under
    /// Hoot's panels, so the README's screenshots look the same on any Mac and show nothing of what
    /// else is open. Clicks and focus pass through it.
    @MainActor
    enum ScreenshotBackdrop {
        static var window: NSWindow?

        static func showIfRequested() {
            guard ProcessInfo.processInfo.arguments.contains("-HootScreenshotBackdrop"),
                  let screen = NSScreen.main else { return }
            let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            // Over the menu bar and every app, under Hoot's panels.
            window.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
            window.ignoresMouseEvents = true
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            window.contentView = NSHostingView(rootView: Gradient())
            window.setAccessibilityElement(false)
            window.setFrame(screen.frame, display: true)
            window.orderFrontRegardless()
            self.window = window
        }

        private struct Gradient: View {
            @Environment(\.colorScheme) private var colorScheme

            var body: some View {
                let light = [
                    Color(red: 0.66, green: 0.76, blue: 0.98),
                    Color(red: 0.95, green: 0.86, blue: 0.80),
                    Color(red: 0.97, green: 0.78, blue: 0.60),
                    Color(red: 0.78, green: 0.89, blue: 0.84),
                ]
                let dark = [
                    Color(red: 0.12, green: 0.16, blue: 0.32),
                    Color(red: 0.22, green: 0.14, blue: 0.26),
                    Color(red: 0.30, green: 0.18, blue: 0.14),
                    Color(red: 0.10, green: 0.22, blue: 0.22),
                ]
                let colors = colorScheme == .dark ? dark : light
                MeshGradient(
                    width: 2, height: 2,
                    points: [[0, 0], [1, 0], [0, 1], [1, 1]],
                    colors: [colors[0], colors[1], colors[3], colors[2]]
                )
                .ignoresSafeArea()
                .accessibilityHidden(true)
            }
        }
    }
#endif
