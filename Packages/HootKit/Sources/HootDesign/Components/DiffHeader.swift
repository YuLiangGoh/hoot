import SwiftUI

/// The side panel's header over a diff: status marker, file name and folder (and the old path for a
/// rename), line counts, Open in… and Close.
public struct DiffHeader: View {
    let path: String
    let oldPath: String?
    let status: FileStatus
    let additions: Int?
    let deletions: Int?
    let openTargets: [OpenTarget]
    let onOpen: (OpenTarget) -> Void
    let onClose: () -> Void
    /// A commit's file: back to the commit (Phase 12). `nil` for none.
    let back: (label: String, action: () -> Void)?
    /// Inline or side by side (Phase 21), and what switches it. `nil` for no switch.
    let layout: DiffLayout?
    let onToggleLayout: () -> Void

    /// - Parameter back: Shows a back button first, labelled for VoiceOver and its tooltip ("Back to Commit a1b2c3d").
    public init(
        path: String,
        oldPath: String? = nil,
        status: FileStatus,
        additions: Int?,
        deletions: Int?,
        openTargets: [OpenTarget],
        onOpen: @escaping (OpenTarget) -> Void,
        onClose: @escaping () -> Void,
        back: (label: String, action: () -> Void)? = nil,
        layout: DiffLayout? = nil,
        onToggleLayout: @escaping () -> Void = {}
    ) {
        self.path = path
        self.oldPath = oldPath
        self.status = status
        self.additions = additions
        self.deletions = deletions
        self.openTargets = openTargets
        self.onOpen = onOpen
        self.onClose = onClose
        self.back = back
        self.layout = layout
        self.onToggleLayout = onToggleLayout
    }

    private var file: String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    private var directory: String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[...slash])
    }

    public var body: some View {
        HStack(spacing: HootSpace.s8) {
            if let back {
                HootButton(systemImage: "chevron.left", label: back.label, action: back.action)
                    .accessibilityIdentifier("diff-back")
                    .padding(.leading, HootSpace.s8 - HootSpace.s14)
            }
            StatusMarker(status)
            VStack(alignment: .leading, spacing: 0) {
                Text(file)
                    .font(HootType.repoName.font)
                    .foregroundStyle(HootColor.textPrimary)
                    .strikethrough(status == .deleted, color: HootColor.danger.opacity(0.6))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(oldPath.map { "Renamed from \($0)" } ?? (directory.isEmpty ? "Repository root" : directory))
                    .font(HootType.meta.font)
                    .foregroundStyle(HootColor.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            .help(oldPath.map { "\($0) → \(path)" } ?? path)
            Spacer(minLength: HootSpace.s8)
            HStack(spacing: HootSpace.s6) {
                if let additions, additions > 0 {
                    Text("+\(additions)").foregroundStyle(HootColor.success)
                }
                if let deletions, deletions > 0 {
                    Text("−\(deletions)").foregroundStyle(HootColor.danger)
                }
            }
            .font(HootType.mono.font)
            .monospacedDigit()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(countsDescription)
            .accessibilityAddTraits(.isStaticText)
            .accessibilityHidden(countsDescription.isEmpty)
            if let layout {
                DiffLayoutButton(layout, action: onToggleLayout)
            }
            OpenMenuButton(openTargets, onOpen: onOpen)
            HootButton(systemImage: "xmark", label: back == nil ? "Close Diff" : "Close Commit", action: onClose)
        }
        .padding(.leading, HootSpace.s14)
        .padding(.trailing, HootSpace.s8)
        .padding(.vertical, HootSpace.s10)
        .accessibilityElement(children: .contain)
    }

    private var countsDescription: String {
        [
            additions.flatMap { $0 > 0 ? "\($0) added" : nil },
            deletions.flatMap { $0 > 0 ? "\($0) removed" : nil },
        ].compactMap(\.self).joined(separator: ", ")
    }
}

/// What the side panel shows instead of lines: a binary file, a diff too large to show, a conflict,
/// a submodule, a change of mode only. Says what and why, with what to do next when there is something.
public struct DiffNotice: View {
    let systemImage: String
    let title: String
    let detail: String?
    let openTargets: [OpenTarget]
    let onOpen: (OpenTarget) -> Void

    /// - Parameter openTargets: Offers Open, with a menu of where, when the file is best looked at
    ///   elsewhere (too large, conflicted). Empty for none.
    public init(
        systemImage: String,
        title: String,
        detail: String? = nil,
        openTargets: [OpenTarget] = [],
        onOpen: @escaping (OpenTarget) -> Void = { _ in }
    ) {
        self.systemImage = systemImage
        self.title = title
        self.detail = detail
        self.openTargets = openTargets
        self.onOpen = onOpen
    }

    public var body: some View {
        VStack(spacing: HootSpace.s8) {
            Image(systemName: systemImage)
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(HootColor.textSecondary)
                .accessibilityHidden(true)
            Text(title)
                .font(HootType.repoName.font)
                .foregroundStyle(HootColor.textPrimary)
            if let detail {
                Text(detail)
                    .font(HootType.body.font)
                    .foregroundStyle(HootColor.textSecondary)
            }
            if !openTargets.isEmpty {
                OpenMenuButton(openTargets, style: .labeled, onOpen: onOpen)
                    .padding(.top, HootSpace.s4)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 320)
        .padding(HootSpace.s16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }
}

/// Switches a diff between inline and side by side (⇧⌘D). Its symbol and name say what it switches to.
public struct DiffLayoutButton: View {
    let layout: DiffLayout
    let action: () -> Void

    public init(_ layout: DiffLayout, action: @escaping () -> Void) {
        self.layout = layout
        self.action = action
    }

    public var body: some View {
        let label = layout == .inline ? "Show Side by Side" : "Show Inline"
        HootButton(systemImage: layout == .inline ? "rectangle.split.2x1" : "rectangle", label: label, action: action)
            .keyboardShortcut("d", modifiers: [.command, .shift])
            .help("\(label) (⇧⌘D)")
            .accessibilityIdentifier("diff-layout")
    }
}
