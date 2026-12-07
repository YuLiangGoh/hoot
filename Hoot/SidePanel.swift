import AppKit
import HootFeatures
import SwiftUI

/// The panel beside the popover for what doesn't fit in it: a file's diff, a commit's detail.
///
/// A second borderless panel on the same glass, attached to the popover as a child window, so the
/// two move, order and hide together. It can take keyboard focus, for selecting and copying; focus
/// moving between it and the popover closes neither (see `PanelMenuBarHost+SidePanel`). Unlike the
/// popover's window, it's exactly the size of its glass: it's always as tall as the popover's.
final class SidePanel: NSPanel {
    var onEscape: (() -> Void)?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: SidePanelPlacement.preferredWidth, height: 400),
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
        animationBehavior = .none // NSWindow.appear(at:takesFocus:) animates it
        identifier = NSUserInterfaceItemIdentifier("hoot-side-panel")
    }

    override var canBecomeKey: Bool {
        true
    }

    override var canBecomeMain: Bool {
        false
    }

    /// A click while the popover has focus takes it first, then goes where it was aimed. Otherwise
    /// AppKit spends it on making the panel key: the views inside the diff's scroll view don't act on
    /// a window's first click, so the line under it wouldn't be selected.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || event.type == .rightMouseDown, !isKeyWindow {
            makeKey()
        }
        super.sendEvent(event)
    }

    override func cancelOperation(_: Any?) {
        onEscape?()
    }

    /// Shows `view` on the glass. `label` names the panel for VoiceOver ("Diff of user.ts").
    func setContent(_ view: some View, label: String) {
        let bounds = NSRect(origin: .zero, size: frame.size)
        let backdrop = PopoverPanel.backdrop()
        backdrop.frame = bounds
        backdrop.autoresizingMask = [.width, .height]
        let hosting = LayoutHostingView(rootView: view)
        hosting.frame = bounds
        hosting.autoresizingMask = [.width, .height]
        let container = NSView(frame: bounds)
        container.addSubview(backdrop)
        container.addSubview(hosting)
        // Layout only: VoiceOver goes from the panel straight to the content.
        container.setAccessibilityElement(false)
        contentView = container
        setAccessibilityLabel(label)
    }
}
