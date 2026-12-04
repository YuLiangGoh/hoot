import AppKit
import HootDesign
import HootFeatures
import SwiftUI

/// Spike A, option "panel": an `NSStatusItem` that shows a borderless `NSPanel` hosting SwiftUI.
///
/// Unlike `MenuBarExtra`, this can be opened and closed from code (global hotkey),
/// and we control focus, Esc, sizing and the material.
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
        guard let button = statusItem.button, let buttonWindow = button.window else { return }
        panel.layoutToFit()
        let buttonFrame = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let screen = buttonWindow.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        var origin = NSPoint(
            x: buttonFrame.midX - panel.frame.width / 2,
            y: buttonFrame.minY - panel.frame.height - 4
        )
        // Keep the whole panel on screen.
        origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - panel.frame.width - 8)
        panel.setFrameOrigin(origin)
        button.highlight(true)
        panel.makeKeyAndOrderFront(nil)
        model.popoverDidOpen()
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
