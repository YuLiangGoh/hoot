import AppKit
import SwiftUI

/// An `NSHostingView` that isn't an accessibility element of its own: VoiceOver skips straight to
/// its content. `NSHostingView` is otherwise an unnamed group (and ignores `setAccessibilityElement`),
/// which says nothing and adds a step for every window it hosts.
public final class LayoutHostingView<Content: View>: NSHostingView<Content> {
    override public func isAccessibilityElement() -> Bool {
        false
    }
}
