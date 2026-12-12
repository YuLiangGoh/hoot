import AppKit
import HootDesign
import HootFeatures
import SwiftUI

/// The side panel: shown beside the popover, closed with it. It shows the open diff or commit (`SidePanelView`).
///
/// Focus: the popover closes when it loses key status, like a menu. Clicking the side panel makes it
/// key, which takes key status from the popover, and clicking the popover takes it back. Neither
/// closes then; anything else that takes focus (another app, the desktop, the owl) closes both.
extension PanelMenuBarHost {
    var isSidePanelOpen: Bool {
        sidePanel.isVisible
    }

    /// Shows `view` beside the popover, or swaps what it shows. Focus stays where it is, so ↑ and ↓
    /// keep moving through the popover's list.
    func showSidePanel(_ view: some View, label: String) {
        guard panel.isVisible else { return }
        let isNew = !sidePanel.isVisible
        sidePanel.setContent(view, label: label)
        let frame = sidePanelFrame()
        sidePanel.setFrame(frame, display: false)
        if isNew {
            panel.addChildWindow(sidePanel, ordered: .above)
            sidePanel.appear(at: frame.origin, takesFocus: false)
        }
    }

    /// Closes the side panel. With `returningFocus`, the popover takes keyboard focus back (after Esc
    /// in the side panel). Returns whether it was open.
    @discardableResult
    func closeSidePanel(returningFocus: Bool = false) -> Bool {
        guard sidePanel.isVisible else { return false }
        let hadFocus = sidePanel.isKeyWindow
        if returningFocus || hadFocus, panel.isVisible {
            movingFocus { panel.makeKey() }
        }
        panel.removeChildWindow(sidePanel)
        sidePanel.orderOut(nil)
        // Closed by Esc, the popover closing or another app: the model's diff or commit goes with it.
        model.sidePanelDidClose()
        return true
    }

    /// Tab into the diff's lines, or ⇧Tab back out of them: neither panel closes.
    func focusSidePanel(_ focused: Bool) {
        guard sidePanel.isVisible else { return }
        movingFocus { (focused ? sidePanel : panel).makeKey() }
    }

    /// A conflict's diff opened or closed: it's always side by side, so the panel's width follows.
    func sidePanelWidthChanged() {
        placeSidePanel()
    }

    /// Keeps the side panel beside the popover's glass as the popover changes height.
    func placeSidePanel() {
        guard sidePanel.isVisible else { return }
        sidePanel.setFrame(sidePanelFrame(), display: true)
    }

    private func sidePanelFrame() -> NSRect {
        let glass = panel.glassFrame
        let screen = panel.screen ?? NSScreen.screens.first { $0.frame.intersects(glass) } ?? NSScreen.main
        let wide = settings.diffLayout == .sideBySide || model.openDiffConflictSides != nil
        let width = wide ? SidePanelPlacement.sideBySideWidth : SidePanelPlacement.preferredWidth
        return SidePanelPlacement.frame(beside: glass, visibleFrame: screen?.visibleFrame ?? glass, preferredWidth: width)
    }

    /// Whether `window` (the popover or the side panel) lost key status to the other one: a click in
    /// it, or Hoot moving focus itself.
    func focusStaysInHoot(leaving window: NSWindow) -> Bool {
        if isMovingFocus {
            return true
        }
        let other: NSWindow = window === panel ? sidePanel : panel
        return other.isVisible && NSApp.currentEvent?.window === other
    }

    private func movingFocus(_ body: () -> Void) {
        isMovingFocus = true
        body()
        isMovingFocus = false
    }
}
