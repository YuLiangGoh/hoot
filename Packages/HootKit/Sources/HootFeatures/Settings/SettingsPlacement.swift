import CoreGraphics

/// Where the Settings window opens. Hoot keeps one Settings window for the whole run, so without
/// this it would reopen wherever it first appeared, even after the popover moved to another display.
public enum SettingsPlacement {
    /// The frame to give a Settings window that isn't showing, so it opens on the display in use
    /// (`visibleFrame`, the popover's or the pointer's), or `nil` to leave it where it is: it's
    /// already wholly on that display, where the person may have put it.
    public static func frame(for window: CGRect, in visibleFrame: CGRect) -> CGRect? {
        if visibleFrame.contains(window) {
            return nil
        }
        // As AppKit's `center()` does: centred across, a little above the middle.
        let x = visibleFrame.midX - window.width / 2
        let y = visibleFrame.minY + (visibleFrame.height - window.height) * 2 / 3
        // Too tall for the display: keep the title bar on screen.
        let top = min(y + window.height, visibleFrame.maxY)
        return CGRect(x: x.rounded(), y: (top - window.height).rounded(), width: window.width, height: window.height)
    }
}
