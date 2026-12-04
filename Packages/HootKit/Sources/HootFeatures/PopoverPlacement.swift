import CoreGraphics

/// Where the popover panel goes on screen. Pure geometry, in AppKit screen coordinates (origin bottom-left).
public enum PopoverPlacement {
    public static let gap: CGFloat = 4
    public static let margin: CGFloat = 8

    /// - Parameters:
    ///   - size: The panel size.
    ///   - anchor: The menu bar icon's frame on screen, or `nil` when the icon isn't visible.
    ///     macOS hides status items that don't fit, e.g. behind the notch on a crowded menu bar,
    ///     and the popover must still open from the global hotkey.
    ///   - visibleFrame: The screen's visible frame (below the menu bar, excluding the Dock).
    /// - Returns: The panel's origin. Centred under the icon when there is one, otherwise at the
    ///   top-right of the screen, and always kept fully inside `visibleFrame`.
    public static func origin(size: CGSize, anchor: CGRect?, visibleFrame: CGRect) -> CGPoint {
        var origin = if let anchor {
            CGPoint(x: anchor.midX - size.width / 2, y: anchor.minY - size.height - gap)
        } else {
            CGPoint(x: visibleFrame.maxX - size.width - margin, y: visibleFrame.maxY - size.height - gap)
        }
        origin.x = clamp(origin.x, min: visibleFrame.minX + margin, max: visibleFrame.maxX - size.width - margin)
        origin.y = clamp(origin.y, min: visibleFrame.minY, max: visibleFrame.maxY - size.height)
        return origin
    }

    /// Whether a status item's window frame is a usable anchor.
    /// A hidden status item reports a zero-height frame at the screen origin.
    public static func isUsableAnchor(_ frame: CGRect, isOnScreen: Bool, screenFrame: CGRect) -> Bool {
        isOnScreen && frame.height > 0 && frame.width > 0 && screenFrame.intersects(frame)
    }

    private static func clamp(_ value: CGFloat, min lower: CGFloat, max upper: CGFloat) -> CGFloat {
        // If the panel is larger than the screen, pin it to the lower bound.
        Swift.max(lower, Swift.min(value, upper))
    }
}
