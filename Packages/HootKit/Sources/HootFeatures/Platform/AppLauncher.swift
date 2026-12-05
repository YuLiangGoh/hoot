import AppKit

/// An app a repository can be opened in.
public struct ExternalApp: Equatable, Sendable, Identifiable {
    public var bundleIdentifier: String
    public var name: String
    public var systemImage: String

    public var id: String {
        bundleIdentifier
    }

    /// Code editors Hoot looks for, in order, until Settings lets you choose one (Phase 7).
    static let editors: [ExternalApp] = [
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

    /// The first installed code editor, until Settings lets you choose one (Phase 7).
    public var editor: ExternalApp? {
        ExternalApp.editors.first { isInstalled($0.bundleIdentifier) }
    }

    /// The first installed editor, then Terminal: the "Open in" items of the row menu (spec 6.6).
    public var openInApps: [ExternalApp] {
        [editor, ExternalApp.terminal].compactMap(\.self)
    }
}
