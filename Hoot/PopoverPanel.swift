import AppKit
import HootDesign
import HootFeatures
import SwiftUI

/// A borderless panel that can take keyboard focus (for the search field)
/// without activating the app, like a menu.
///
/// The window and the SwiftUI view in it are always the popover's maximum height, and never resize.
/// The content is drawn at the top; only the glass behind it is sized to the content, and the rest
/// of the window is fully transparent, so clicks there go to whatever is underneath.
///
/// Resizing the window, or the SwiftUI view, while the popover shows made everything jump: the old
/// drawing stays pinned to the bottom edge until SwiftUI redraws, so for a frame or two the header
/// moved by the change in height.
final class PopoverPanel: NSPanel {
    var onEscape: (() -> Void)?
    /// Called when the glass changes height, for the side panel to follow.
    var onGlassResize: (() -> Void)?
    private var hostingView: NSView?
    /// The glass behind the content, sized to it.
    private var backdropView: NSView?
    /// The height SwiftUI last reported. SwiftUI reports only changes, so a popover whose content
    /// never changes after launch (no repositories yet) must reuse it each time it opens.
    private var contentHeight: CGFloat?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: HootSize.popoverWidth, height: HootSize.popoverMaxHeight),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        isFloatingPanel = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        hidesOnDeactivate = false
        isMovable = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        animationBehavior = .none // PopoverPanel.appear(at:) animates it
        identifier = NSUserInterfaceItemIdentifier("hoot-popover")
        setAccessibilityLabel("Hoot")
    }

    override var canBecomeKey: Bool {
        true
    }

    override var canBecomeMain: Bool {
        false
    }

    override func cancelOperation(_: Any?) {
        onEscape?()
    }

    /// A click while the side panel has focus takes it back first, then goes where it was aimed, as in
    /// `SidePanel`. Otherwise AppKit spends it on making the popover key, and the History row or file
    /// under it (inside the list's scroll view) doesn't act on it.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || event.type == .rightMouseDown, !isKeyWindow {
            makeKey()
        }
        super.sendEvent(event)
    }

    func setContent(_ view: some View) {
        let hosting = LayoutHostingView(rootView: view)
        // Always the panel's full height, never resized: the content is drawn at its top, with its
        // own tint and rounded corners, and the rest stays clear. See the type's comment.
        hosting.sizingOptions = []
        hosting.frame = NSRect(x: 0, y: 0, width: HootSize.popoverWidth, height: HootSize.popoverMaxHeight)
        let backdrop = Self.backdrop()
        backdrop.frame = NSRect(x: 0, y: 0, width: HootSize.popoverWidth, height: contentHeight ?? 200)
        let container = TopDownView(frame: hosting.frame)
        container.addSubview(backdrop)
        container.addSubview(hosting)
        // Layout only: VoiceOver goes from the panel straight to the content.
        container.setAccessibilityElement(false)
        contentView = container
        hostingView = hosting
        backdropView = backdrop
    }

    /// One translucent layer behind the content, as the design system requires: Liquid Glass on
    /// macOS 26, the popover material before it. Both turn opaque under Reduce Transparency.
    static func backdrop() -> NSView {
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = HootGlass.panelRadius
            // Clipped as well, so the window's shadow, which follows what's drawn, has rounded
            // corners too: the glass's own rounding alone leaves it square.
            glass.wantsLayer = true
            glass.layer?.cornerRadius = HootGlass.panelRadius
            glass.layer?.cornerCurve = .continuous
            glass.layer?.masksToBounds = true
            return glass
        }
        let material = NSVisualEffectView()
        material.material = .popover
        material.blendingMode = .behindWindow
        material.state = .active
        material.wantsLayer = true
        material.layer?.cornerRadius = HootGlass.panelRadius
        material.layer?.cornerCurve = .continuous
        material.layer?.masksToBounds = true
        return material
    }

    /// Sizes the glass to its SwiftUI content before the panel opens.
    func layoutToFit() {
        guard let hostingView else { return }
        hostingView.layoutSubtreeIfNeeded()
        if let contentHeight {
            setHeight(contentHeight)
        }
    }

    func contentHeightDidChange(_ height: CGFloat) {
        contentHeight = height
        setHeight(height)
    }

    /// Sizes the glass to the content, top edge fixed. The window keeps its size.
    func setHeight(_ height: CGFloat) {
        guard let backdropView else { return }
        let height = min(max(height, 1).rounded(.up), HootSize.popoverMaxHeight)
        guard abs(backdropView.frame.height - height) > 0.5 else { return }
        backdropView.frame = NSRect(x: 0, y: 0, width: HootSize.popoverWidth, height: height)
        // The window's shadow follows what's drawn, so it has to be worked out again.
        invalidateShadow()
        onGlassResize?()
    }

    /// The glass on screen: the visible popover. The window itself is always the maximum height.
    var glassFrame: NSRect {
        let height = backdropView?.frame.height ?? frame.height
        return NSRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height)
    }
}

/// Lays out from the top, so the glass stays under the menu bar whatever its height.
final class TopDownView: NSView {
    override var isFlipped: Bool {
        true
    }
}
