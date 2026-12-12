import SwiftUI

/// The side panel's header over a stash diff (Phase 15).
public struct StashHeader: View {
    let ref: String
    let isDisabled: Bool
    let onPop: () -> Void
    let onApply: () -> Void
    let onDrop: () -> Void
    let onClose: () -> Void
    let layout: DiffLayout?
    let onToggleLayout: () -> Void

    public init(
        ref: String,
        isDisabled: Bool = false,
        onPop: @escaping () -> Void = {},
        onApply: @escaping () -> Void = {},
        onDrop: @escaping () -> Void = {},
        onClose: @escaping () -> Void = {},
        layout: DiffLayout? = nil,
        onToggleLayout: @escaping () -> Void = {}
    ) {
        self.ref = ref
        self.isDisabled = isDisabled
        self.onPop = onPop
        self.onApply = onApply
        self.onDrop = onDrop
        self.onClose = onClose
        self.layout = layout
        self.onToggleLayout = onToggleLayout
    }

    public var body: some View {
        HStack(spacing: HootSpace.s8) {
            Image(systemName: "archivebox")
                .font(.system(size: 13))
                .foregroundStyle(HootColor.textSecondary)
                .accessibilityHidden(true)
            HStack(spacing: HootSpace.s4) {
                Text("Stash")
                    .font(HootType.repoName.font)
                    .foregroundStyle(HootColor.textPrimary)
                Text(ref)
                    .font(HootType.mono.font)
                    .foregroundStyle(HootColor.textSecondary)
            }
            Spacer(minLength: HootSpace.s6)
            HootButton("Pop", size: .small, action: onPop)
                .disabled(isDisabled)
                .accessibilityIdentifier("stash-panel-pop")
            HootButton("Apply", kind: .plain, size: .small, action: onApply)
                .disabled(isDisabled)
                .accessibilityIdentifier("stash-panel-apply")
            HootButton("Drop…", kind: .danger, size: .small, action: onDrop)
                .disabled(isDisabled)
                .accessibilityIdentifier("stash-panel-drop")
            if let layout {
                DiffLayoutButton(layout, action: onToggleLayout)
            }
            HootButton(systemImage: "xmark", label: "Close", action: onClose)
                .help("Close (Esc)")
                .accessibilityIdentifier("stash-panel-close")
        }
        .padding(.horizontal, HootSpace.s12)
        .padding(.vertical, HootSpace.s10)
    }
}

/// One file inside a stash diff in the side panel.
public struct StashDiffFileModel: Identifiable, Equatable, Sendable {
    public let path: String
    public let oldPath: String?
    public let status: FileStatus
    public let additions: Int
    public let deletions: Int
    public let rows: [DiffRow]
    public let notice: String?

    public var id: String {
        path
    }

    public init(
        path: String,
        oldPath: String? = nil,
        status: FileStatus,
        additions: Int = 0,
        deletions: Int = 0,
        rows: [DiffRow] = [],
        notice: String? = nil
    ) {
        self.path = path
        self.oldPath = oldPath
        self.status = status
        self.additions = additions
        self.deletions = deletions
        self.rows = rows
        self.notice = notice
    }
}

/// Display model for a stash's diff in the side panel.
public struct StashDiffModel: Equatable, Sendable {
    public let message: String
    public let branch: String?
    public let date: String
    public let untrackedOmitted: Bool
    public let files: [StashDiffFileModel]

    public init(
        message: String,
        branch: String? = nil,
        date: String,
        untrackedOmitted: Bool = false,
        files: [StashDiffFileModel]
    ) {
        self.message = message
        self.branch = branch
        self.date = date
        self.untrackedOmitted = untrackedOmitted
        self.files = files
    }

    var filesTitle: String {
        let count = files.count
        return "\(count) \(count == 1 ? "file" : "files") changed"
    }
}

/// Multi-file diff view for a stash in the side panel (Phase 15).
public struct StashDiffView: View {
    let model: StashDiffModel
    let layout: DiffLayout

    public init(_ model: StashDiffModel, layout: DiffLayout = .inline) {
        self.model = model
        self.layout = layout
    }

    public var body: some View {
        GeometryReader { proxy in
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: HootSpace.s10) {
                    VStack(alignment: .leading, spacing: HootSpace.s4) {
                        Text(model.message)
                            .font(HootType.body.font.weight(.medium))
                            .foregroundStyle(HootColor.textPrimary)
                            .textSelection(.enabled)
                            .accessibilityLabel(model.message)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("stash-message")
                        HStack(spacing: HootSpace.s6) {
                            if let branch = model.branch {
                                Text("On \(branch)")
                                    .font(HootType.mono.font)
                                Text("·").accessibilityHidden(true)
                            }
                            Text(model.date)
                            Text("·").accessibilityHidden(true)
                            Text(model.filesTitle)
                        }
                        .font(HootType.meta.font)
                        .foregroundStyle(HootColor.textSecondary)
                        if model.untrackedOmitted {
                            InlineFeedback(
                                .info,
                                message: "Git 2.32 or newer is needed to include untracked files in a stash diff. "
                                    + "Showing tracked files only.",
                                compact: true
                            )
                            .padding(.top, HootSpace.s4)
                        }
                    }
                    .padding(.horizontal, HootSpace.s12)
                    .padding(.top, HootSpace.s10)
                    .frame(minWidth: proxy.size.width, alignment: .leading)

                    ForEach(model.files) { file in
                        VStack(alignment: .leading, spacing: 0) {
                            fileHeader(file, minWidth: proxy.size.width)
                            if let notice = file.notice {
                                Text(notice)
                                    .font(HootType.meta.font)
                                    .foregroundStyle(HootColor.textSecondary)
                                    .padding(.horizontal, HootSpace.s12)
                                    .padding(.vertical, HootSpace.s8)
                            } else if layout == .sideBySide, proxy.size.width >= SideBySideLines.minimumWidth {
                                SideBySideLines(SideBySideRows.make(file.rows), minWidth: proxy.size.width)
                            } else {
                                DiffLines(file.rows, minWidth: proxy.size.width)
                            }
                        }
                    }
                }
                .padding(.bottom, HootSpace.s12)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Stash diff")
            }
        }
    }

    private func fileHeader(_ file: StashDiffFileModel, minWidth: CGFloat) -> some View {
        HStack(spacing: HootSpace.s6) {
            StatusMarker(file.status)
            Text(file.oldPath.map { "\($0) → \(file.path)" } ?? file.path)
                .font(HootType.path.font)
                .foregroundStyle(HootColor.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: HootSpace.s8)
            if file.additions > 0 || file.deletions > 0 {
                HStack(spacing: HootSpace.s4) {
                    if file.additions > 0 {
                        Text("+\(file.additions)")
                            .foregroundStyle(HootColor.success)
                    }
                    if file.deletions > 0 {
                        Text("−\(file.deletions)")
                            .foregroundStyle(HootColor.danger)
                    }
                }
                .font(HootType.mono.font)
                .monospacedDigit()
            }
        }
        .padding(.horizontal, HootSpace.s12)
        .padding(.vertical, HootSpace.s6)
        .frame(minWidth: minWidth, alignment: .leading)
        .background(HootColor.surfaceSecondary)
        .overlay(alignment: .top) {
            Rectangle().fill(HootColor.separator).frame(height: 0.5)
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(HootColor.separator).frame(height: 0.5)
        }
    }
}
