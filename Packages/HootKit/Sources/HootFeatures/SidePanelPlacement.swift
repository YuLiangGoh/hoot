import CoreGraphics

/// Where the side panel goes (diffs, commit detail): beside the popover, top edges level, as tall as
/// the popover's glass. Pure geometry, in AppKit screen coordinates (origin bottom-left).
public enum SidePanelPlacement {
    public static let preferredWidth: CGFloat = 560
    /// Narrower than this and a diff is no better than in the popover: the panel goes over it instead.
    public static let minimumWidth: CGFloat = 420
    public static let gap: CGFloat = 8

    /// - Parameters:
    ///   - popover: The popover's glass on screen (the visible part of its window).
    ///   - visibleFrame: The screen's visible frame.
    /// - Returns: The side panel's frame: on whichever side of the popover has more room, as wide as
    ///   fits up to `preferredWidth`. If neither side fits `minimumWidth`, over the popover's right
    ///   edge, kept on screen.
    public static func frame(beside popover: CGRect, visibleFrame: CGRect) -> CGRect {
        let margin = PopoverPlacement.margin
        let roomLeft = popover.minX - gap - (visibleFrame.minX + margin)
        let roomRight = visibleFrame.maxX - margin - (popover.maxX + gap)
        let room = max(roomLeft, roomRight)
        if room >= minimumWidth {
            let width = min(preferredWidth, room)
            let x = roomLeft >= roomRight ? popover.minX - gap - width : popover.maxX + gap
            return CGRect(x: x, y: popover.minY, width: width, height: popover.height)
        }
        let width = min(preferredWidth, visibleFrame.width - 2 * margin)
        let x = min(max(popover.maxX - width, visibleFrame.minX + margin), visibleFrame.maxX - margin - width)
        return CGRect(x: x, y: popover.minY, width: width, height: popover.height)
    }
}
