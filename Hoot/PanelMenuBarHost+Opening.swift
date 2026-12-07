import AppKit

extension PanelMenuBarHost {
    /// Opens the popover once the owl has settled in the menu bar. Right after launch macOS hasn't
    /// placed it yet, then slides it into place: opening sooner puts the popover in the screen's corner,
    /// or below where the owl ends up. If the owl stays hidden (behind the notch, in a full menu bar),
    /// it opens in the corner after a second and a half.
    func openWhenPlaced() {
        Task { @MainActor [weak self] in
            var last: NSRect?
            for _ in 0 ..< 30 {
                guard let self else { return }
                let frame = statusItemFrame()
                if let frame, frame == last {
                    break
                }
                last = frame
                try? await Task.sleep(for: .milliseconds(50))
            }
            self?.open()
        }
    }
}

extension NSWindow {
    /// How long the popover (and the side panel) take to appear, and how far they drop while they do.
    static let appearDuration: TimeInterval = 0.18
    static let appearDrop: CGFloat = 6

    /// Shows the panel at `origin`: it fades in while dropping a few points from the owl, like a menu.
    /// Under Reduce Motion it only fades. Already open (opened again to move it), it just moves.
    /// `takesFocus` false orders it front without making it key (the side panel leaves focus where it is).
    func appear(at origin: NSPoint, takesFocus: Bool = true) {
        let show = { takesFocus ? self.makeKeyAndOrderFront(nil) : self.orderFront(nil) }
        guard !isVisible else {
            setFrameOrigin(origin)
            show()
            return
        }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        setFrameOrigin(reduceMotion ? origin : NSPoint(x: origin.x, y: origin.y + Self.appearDrop))
        alphaValue = 0
        show()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.appearDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
            if !reduceMotion {
                animator().setFrame(NSRect(origin: origin, size: frame.size), display: true)
            }
        }
    }
}
