import AppKit

extension NSAlert {
    /// An alert with Hoot's icon from its own files. Otherwise macOS draws the copy it cached, which
    /// can be an earlier version's, or a blank placeholder just after an update.
    static func hoot() -> NSAlert {
        let alert = NSAlert()
        alert.icon = Bundle.main.image(forResource: "AppIcon")
        return alert
    }
}
