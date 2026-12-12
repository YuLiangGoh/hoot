import HootCore
import HootDesign
import HootGit
import SwiftUI

/// The side panel's content: the open diff's header, then its lines or a notice. Follows the model,
/// so clicking another file swaps it, and reloads when the file changes on disk.
public struct DiffPanelView: View {
    let model: PopoverModel
    let settings: AppSettings?

    public init(model: PopoverModel, settings: AppSettings? = nil) {
        self.model = model
        self.settings = settings
    }

    /// What the open diff depends on: when any of it changes, it's read again (or closed).
    private struct ReloadKey: Equatable {
        var change: FileChange?
        var lastActivity: Date?
        var expandedID: UUID?
        var tab: RepoTab?
    }

    private var reloadKey: ReloadKey {
        let id = model.openDiff?.repositoryID
        return ReloadKey(
            change: model.openDiffChange,
            lastActivity: id.flatMap { model.item($0)?.snapshot.status?.lastActivity },
            expandedID: model.expandedID,
            tab: id.map { model.draft($0).tab }
        )
    }

    public var body: some View {
        VStack(spacing: 0) {
            if let open = model.openDiff, let change = model.openDiffChange {
                // A conflict is always ours beside theirs (Phase 22), so the layout switch doesn't apply.
                let isConflict = model.openDiffConflictSides != nil
                DiffHeader(
                    path: change.path,
                    oldPath: change.originalPath,
                    status: FileStatus(rawValue: change.kind.rawValue) ?? .modified,
                    additions: change.submodule == nil ? change.additions : nil,
                    deletions: change.submodule == nil ? change.deletions : nil,
                    openTargets: change.kind == .deleted ? [] : model.fileTargets(for: open.repositoryID),
                    onOpen: { model.openFile(open.repositoryID, change, at: $0) },
                    onClose: { model.closeDiff() },
                    layout: isConflict ? nil : settings?.diffLayout,
                    onToggleLayout: { settings?.toggleDiffLayout() }
                )
                Rectangle()
                    .fill(HootColor.separator)
                    .frame(height: 0.5)
                content(open, change)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .hootPanelGround(transparency: settings?.transparency ?? AppSettings.defaultTransparency)
        .clipShape(RoundedRectangle(cornerRadius: HootGlass.panelRadius, style: .continuous))
        .onChange(of: reloadKey) { model.reloadDiff() }
        // A container of its own, so its identifier doesn't spread to the header and the lines.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("diff-panel")
    }

    @ViewBuilder
    private func content(_ open: OpenDiff, _ change: FileChange) -> some View {
        switch open.state {
        case .loading:
            DelayedSpinner()
        case let .failed(message):
            DiffNotice(systemImage: "exclamationmark.triangle", title: "Couldn’t show the diff", detail: message)
        case let .loaded(diff):
            if let notice = DiffPresentation.notice(diff, change) {
                DiffNotice(
                    systemImage: notice.systemImage,
                    title: notice.title,
                    detail: notice.detail,
                    openTargets: notice.offersOpen ? model.fileTargets(for: open.repositoryID) : [],
                    onOpen: { model.openFile(open.repositoryID, change, at: $0) }
                )
            } else {
                DiffView(
                    open.rows,
                    layout: diff.conflictSides == nil ? settings?.diffLayout ?? .inline : .sideBySide,
                    focusRequests: model.diffFocusRequests,
                    columnTitles: diff.conflictSides.map(DiffPresentation.conflictTitles),
                    onLeave: { model.leaveDiff() }
                )
                // Another file starts with nothing selected.
                .id(open.path)
                .padding(.vertical, HootSpace.s4)
                .accessibilityIdentifier("diff-lines")
            }
        }
    }
}

/// A diff usually loads in a few milliseconds: the spinner only shows if it doesn't.
struct DelayedSpinner: View {
    var label = "Loading the diff"
    @State private var isVisible = false

    var body: some View {
        HootSpinner()
            .opacity(isVisible ? 1 : 0)
            .task {
                try? await Task.sleep(for: .milliseconds(300))
                isVisible = true
            }
            .accessibilityLabel(label)
    }
}
