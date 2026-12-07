import AppKit
import Carbon.HIToolbox
import HootDesign
import SwiftUI

/// Records the global shortcut (spec 9.1). Click, then press the keys; Esc cancels, Delete clears.
/// A shortcut needs ⌘, ⌥ or ⌃, so it can't swallow ordinary typing in other apps.
struct HotKeyRecorder: View {
    @Bindable var settings: AppSettings
    @State private var monitor: Any?
    @State private var hint: String?

    var body: some View {
        VStack(alignment: .trailing, spacing: HootSpace.s4) {
            HStack(spacing: HootSpace.s6) {
                Button(action: toggleRecording) {
                    Text(label)
                        .font(settings.isRecordingHotKey ? .body : .body.monospaced())
                        .frame(minWidth: 120)
                }
                .accessibilityIdentifier("hotkey-recorder")
                .accessibilityLabel("Shortcut")
                .accessibilityValue(settings.isRecordingHotKey ? "Recording" : settings.hotKey?.displayString ?? "None")
                if !settings.isRecordingHotKey, settings.hotKey != HotKey.standard {
                    Button("Use \(HotKey.standard.displayString)") { settings.hotKey = .standard }
                        .accessibilityIdentifier("hotkey-default")
                }
                if !settings.isRecordingHotKey, settings.hotKey != nil {
                    Button("Clear") { settings.hotKey = nil }
                        .accessibilityIdentifier("hotkey-clear")
                }
            }
            if let hint {
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(HootColor.textSecondary)
            }
        }
        .onDisappear(perform: stop)
    }

    private var label: String {
        if settings.isRecordingHotKey {
            return "Type a shortcut…"
        }
        return settings.hotKey?.displayString ?? "None"
    }

    private func toggleRecording() {
        if settings.isRecordingHotKey {
            stop()
        } else {
            start()
        }
    }

    private func start() {
        settings.isRecordingHotKey = true
        hint = "Press Esc to cancel or Delete to remove the shortcut."
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { record(event) }
            return nil
        }
    }

    private func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        hint = nil
        settings.isRecordingHotKey = false
    }

    private func record(_ event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch (Int(event.keyCode), modifiers.isEmpty) {
        case (kVK_Escape, true):
            stop()
        case (kVK_Delete, true), (kVK_ForwardDelete, true):
            settings.hotKey = nil
            stop()
        default:
            guard let hotKey = Self.hotKey(for: event) else {
                hint = "Include ⌘, ⌥ or ⌃, for example ⌥⌘G."
                NSSound.beep()
                return
            }
            settings.hotKey = hotKey
            stop()
        }
    }

    /// The shortcut for a key press, or `nil` without ⌘, ⌥ or ⌃.
    static func hotKey(for event: NSEvent) -> HotKey? {
        let flags = event.modifierFlags
        guard !flags.isDisjoint(with: [.command, .option, .control]) else { return nil }
        var carbon: UInt32 = 0
        if flags.contains(.command) {
            carbon |= UInt32(cmdKey)
        }
        if flags.contains(.option) {
            carbon |= UInt32(optionKey)
        }
        if flags.contains(.control) {
            carbon |= UInt32(controlKey)
        }
        if flags.contains(.shift) {
            carbon |= UInt32(shiftKey)
        }
        let character = event.characters(byApplyingModifiers: [])?.uppercased() ?? "?"
        return HotKey(
            keyCode: UInt32(event.keyCode),
            carbonModifiers: carbon,
            key: keyNames[Int(event.keyCode)] ?? character
        )
    }

    private static let keyNames: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_Escape: "⎋", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]
}
