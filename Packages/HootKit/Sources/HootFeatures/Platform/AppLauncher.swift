import AppKit

/// An app a repository can be opened in.
public struct ExternalApp: Equatable, Sendable, Identifiable {
    public var bundleIdentifier: String
    public var name: String
    public var systemImage: String

    public var id: String {
        bundleIdentifier
    }

    /// Code editors Hoot supports, in the order it picks one when none is chosen in Settings.
    public static let editors: [ExternalApp] = [
        ExternalApp(
            bundleIdentifier: "com.microsoft.VSCode",
            name: "VS Code",
            systemImage: "chevron.left.forwardslash.chevron.right"
        ),
        ExternalApp(
            bundleIdentifier: "com.todesktop.230313mzl4w4u92",
            name: "Cursor",
            systemImage: "chevron.left.forwardslash.chevron.right"
        ),
        ExternalApp(bundleIdentifier: "dev.zed.Zed", name: "Zed", systemImage: "chevron.left.forwardslash.chevron.right"),
        ExternalApp(
            bundleIdentifier: "com.sublimetext.4",
            name: "Sublime Text",
            systemImage: "chevron.left.forwardslash.chevron.right"
        ),
        ExternalApp(
            bundleIdentifier: "com.apple.dt.Xcode",
            name: "Xcode",
            systemImage: "chevron.left.forwardslash.chevron.right"
        ),
    ]

    public static let terminal = ExternalApp(bundleIdentifier: "com.apple.Terminal", name: "Terminal", systemImage: "terminal")
}

/// Opens folders in other apps and copies paths. The only place the Overview touches NSWorkspace.
@MainActor
public struct AppLauncher {
    public var isInstalled: (String) -> Bool
    public var open: (URL, String) -> Void
    public var reveal: (URL) -> Void
    public var copy: (String) -> Void
    /// The editor chosen in Settings, if any.
    public var preferredEditorID: () -> String? = { nil }

    public init(
        isInstalled: @escaping (String) -> Bool,
        open: @escaping (URL, String) -> Void,
        reveal: @escaping (URL) -> Void,
        copy: @escaping (String) -> Void
    ) {
        self.isInstalled = isInstalled
        self.open = open
        self.reveal = reveal
        self.copy = copy
    }

    public static let system = AppLauncher(
        isInstalled: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil },
        open: { folder, bundleIdentifier in
            guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else { return }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.open([folder], withApplicationAt: app, configuration: configuration)
        },
        reveal: { NSWorkspace.shared.activateFileViewerSelecting([$0]) },
        copy: { text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
    )

    /// The editor chosen in Settings if it's still installed, otherwise the first installed one.
    public var editor: ExternalApp? {
        editor(preferring: nil)
    }

    /// `groupEditorID` (a group's override) if installed, then the one chosen in Settings, then the
    /// first installed editor.
    public func editor(preferring groupEditorID: String?) -> ExternalApp? {
        let installed = installedEditors
        return installed.first { $0.bundleIdentifier == groupEditorID }
            ?? installed.first { $0.bundleIdentifier == preferredEditorID() }
            ?? installed.first
    }

    public var installedEditors: [ExternalApp] {
        ExternalApp.editors.filter { isInstalled($0.bundleIdentifier) }
    }

    /// The first installed editor, then Terminal: the "Open in" items of the row menu (spec 6.6).
    public var openInApps: [ExternalApp] {
        openInApps(preferring: nil)
    }

    public func openInApps(preferring groupEditorID: String?) -> [ExternalApp] {
        [editor(preferring: groupEditorID), ExternalApp.terminal].compactMap(\.self)
    }
}
