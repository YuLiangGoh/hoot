import AppKit
import SwiftUI

/// Somewhere a file can be opened: an editor, the file type's default app, or Finder.
public struct OpenTarget: Sendable, Equatable, Identifiable {
    public var id: String
    /// "Open in VS Code", "Open with Default App", "Show in Finder".
    public var title: String

    public init(id: String, title: String) {
        self.id = id
        self.title = title
    }
}

/// Open, with a menu of where: the button opens in the first target (the usual editor), the arrow
/// beside it lists them all. Two controls, so each has its own name for VoiceOver.
public struct OpenMenuButton: View {
    /// The menu's chevron. AppKit's menu button names itself from its image's description, not from
    /// SwiftUI's label: the symbol's own reads "go down".
    @MainActor static let chevron: NSImage = {
        let image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: "Other Places to Open")
            ?? NSImage()
        // Coloured here too: AppKit draws it, so SwiftUI's foreground style doesn't reach it.
        let configuration = NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold)
            .applying(.init(paletteColors: [HootPalette.textSecondary.nsColor]))
        return image.withSymbolConfiguration(configuration) ?? image
    }()

    public enum Style: Sendable {
        /// An icon, for headers.
        case icon
        /// The first target's title, for notices ("Open in VS Code").
        case labeled
    }

    let targets: [OpenTarget]
    let style: Style
    let onOpen: (OpenTarget) -> Void

    public init(_ targets: [OpenTarget], style: Style = .icon, onOpen: @escaping (OpenTarget) -> Void) {
        self.targets = targets
        self.style = style
        self.onOpen = onOpen
    }

    public var body: some View {
        if let first = targets.first {
            HStack(spacing: 0) {
                switch style {
                case .icon:
                    HootButton(systemImage: "arrow.up.right.square", label: first.title) { onOpen(first) }
                case .labeled:
                    HootButton(first.title) { onOpen(first) }
                }
                if targets.count > 1 {
                    Menu {
                        ForEach(targets) { target in
                            Button(target.title) { onOpen(target) }
                        }
                    } label: {
                        Image(nsImage: Self.chevron)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .frame(width: 18, height: HootSize.controlHeight)
                    .foregroundStyle(HootColor.textSecondary)
                    .help("Other places to open it")
                    .accessibilityLabel("Other Places to Open")
                }
            }
        }
    }
}
