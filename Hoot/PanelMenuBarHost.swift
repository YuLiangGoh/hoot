import AppKit
import HootDesign
import HootFeatures
import SwiftUI

/// The menu bar item: an `NSStatusItem` that shows a borderless `NSPanel` hosting SwiftUI.
///
/// Chosen over SwiftUI `MenuBarExtra` in Phase 0 (Spike A): `MenuBarExtra` can't be opened
/// from code, which the global hotkey needs, and gives no control over focus, Esc or sizing.
@MainActor
final class PanelMenuBarHost: NSObject {
    private let model: PopoverModel
    private let statusItem: NSStatusItem
    private let panel: PopoverPanel
    private var resignObserver: NSObjectProtocol?

    init(model: PopoverModel) {
        self.model = model
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        panel = PopoverPanel()
        super.init()

        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "bird", accessibilityDescription: "Hoot")
            image?.isTemplate = true
            button.image = image
            button.target = self
            button.action = #selector(statusItemClicked)
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
            button.setAccessibilityIdentifier("hoot-status-item")
        }

        panel.setContent(PopoverRootView(model: model))
        panel.onEscape = { [weak self] in
            guard let self else { return }
            if !self.model.handleEscape() {
                close()
            }
        }
        // Clicking anywhere outside the panel closes it, like a menu.
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: panel, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
    }

    var isOpen: Bool {
        panel.isVisible
    }

    func toggle() {
        if isOpen {
            close()
        } else {
            open()
        }
    }

    func open() {
        panel.layoutToFit()
        let anchor = statusItemFrame()
        let screen = anchor.flatMap { frame in NSScreen.screens.first { $0.frame.intersects(frame) } }
            ?? NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
            ?? NSScreen.main
        guard let screen else { return }
        let origin = PopoverPlacement.origin(size: panel.frame.size, anchor: anchor, visibleFrame: screen.visibleFrame)
        panel.setFrameOrigin(origin)
        statusItem.button?.highlight(anchor != nil)
        panel.makeKeyAndOrderFront(nil)
        model.popoverDidOpen()
    }

    /// The menu bar icon's frame on screen, or `nil` if macOS is hiding it
    /// (for example behind the notch when the menu bar is full).
    private func statusItemFrame() -> NSRect? {
        guard let button = statusItem.button, let window = button.window, let screen = window.screen else { return nil }
        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        let isOnScreen = window.isVisible && window.occlusionState.contains(.visible)
        return PopoverPlacement.isUsableAnchor(window.frame, isOnScreen: isOnScreen, screenFrame: screen.frame) ? frame : nil
    }

    func close() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        statusItem.button?.highlight(false)
    }

    @objc private func statusItemClicked() {
        toggle()
    }
}

/// A borderless panel that can take keyboard focus (for the search field)
/// without activating the app, like a menu.
final class PopoverPanel: NSPanel {
    var onEscape: (() -> Void)?
    private var hostingView: NSView?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: HootMetrics.popoverWidth, height: 200),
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
        animationBehavior = .utilityWindow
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

    func setContent(_ view: some View) {
        // One translucent material layer, as the design system requires.
        let material = NSVisualEffectView()
        material.material = .popover
        material.blendingMode = .behindWindow
        material.state = .active
        material.wantsLayer = true
        material.layer?.cornerRadius = HootMetrics.radiusLarge
        material.layer?.masksToBounds = true

        let hosting = NSHostingView(rootView: view)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        material.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: material.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: material.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: material.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: material.bottomAnchor),
        ])
        contentView = material
        hostingView = hosting
    }

    /// Sizes the panel to its SwiftUI content, capped at the popover's max height.
    func layoutToFit() {
        guard let hostingView else { return }
        let fitting = hostingView.fittingSize
        let size = NSSize(
            width: HootMetrics.popoverWidth,
            height: min(fitting.height, HootMetrics.popoverMaxHeight)
        )
        setContentSize(size)
    }
}
