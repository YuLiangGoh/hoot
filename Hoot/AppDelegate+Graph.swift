import AppKit
import HootFeatures

// MARK: - Full graph windows (Phase 19)

extension AppDelegate {
    /// Opens a standalone full graph window for `repositoryID`, or brings the existing one forward.
    ///
    /// Switches Hoot to `.regular` (Dock icon + ⌘Tab + top menu bar) while any graph window is open,
    /// and returns to `.accessory` when the last graph window closes (Phase 19 spike).
    func showGraph(for repositoryID: UUID, selecting commitHash: String? = nil) {
        panelHost?.close()
        guard let store = popoverModel?.store,
              let item = store.items.first(where: { $0.id == repositoryID })
        else { return }

        if let existing = graphWindows[repositoryID] {
            if NSApp.activationPolicy() != .regular {
                NSApp.setActivationPolicy(.regular)
            }
            NSApp.activate(ignoringOtherApps: true)
            if existing.window.isMiniaturized {
                existing.window.deminiaturize(nil)
            }
            existing.window.makeKeyAndOrderFront(nil)
            if let commitHash {
                Task { await existing.model.selectAndEnsureLoaded(commitHash) }
            }
            return
        }

        let model = GraphModel(
            repositoryID: repositoryID,
            repositoryName: item.repository.displayName,
            store: store,
            defaults: settingsDefaults,
            confirmRevert: { [weak self] subject in
                await self?.confirmRevertForGraph(subject: subject) ?? false
            }
        )
        let window = GraphWindow.make(model: model, store: store, settings: settings)
        graphWindows[repositoryID] = (window, model)

        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.graphWindowDidClose(repositoryID)
            }
        }

        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        Task { await model.load(selecting: commitHash) }
    }

    /// Brings the most recently used (or deminiaturized) graph window forward, if any is open.
    /// Returns `true` if a graph window was shown.
    func bringGraphWindowForward() -> Bool {
        guard !graphWindows.isEmpty else { return false }
        let target = NSApp.orderedWindows.first { window in
            graphWindows.values.contains { $0.window === window }
        } ?? graphWindows.values.first?.window
        guard let target else { return false }
        NSApp.activate(ignoringOtherApps: true)
        if target.isMiniaturized {
            target.deminiaturize(nil)
        }
        target.makeKeyAndOrderFront(nil)
        return true
    }

    private func graphWindowDidClose(_ repositoryID: UUID) {
        if let entry = graphWindows.removeValue(forKey: repositoryID) {
            entry.model.close()
        }
        if graphWindows.isEmpty, NSApp.activationPolicy() != .accessory {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    private func confirmRevertForGraph(subject: String) async -> Bool {
        let alert = NSAlert.hoot()
        alert.messageText = "Revert this commit?"
        alert.informativeText = "Revert creates a new commit that undoes “\(subject)”. Nothing is pushed."
        alert.addButton(withTitle: "Revert")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
}
