import HootCore
import HootDesign
import HootGit
import SwiftUI

/// The side panel: the open diff (Changes) or the open commit (History).
public struct SidePanelView: View {
    let model: PopoverModel
    let settings: AppSettings?

    public init(model: PopoverModel, settings: AppSettings? = nil) {
        self.model = model
        self.settings = settings
    }

    public var body: some View {
        if model.openStash != nil {
            StashPanelView(model: model, settings: settings)
        } else if model.openCommit != nil {
            CommitPanelView(model: model, settings: settings)
        } else {
            DiffPanelView(model: model, settings: settings)
        }
    }
}

/// A commit's detail (Phase 12): its header, then its message and files, or one file's diff with
/// a way back. Follows the model, so ↑ and ↓ in History swap it.
struct CommitPanelView: View {
    let model: PopoverModel
    let settings: AppSettings?

    var body: some View {
        VStack(spacing: 0) {
            if let open = model.openCommit {
                if let file = open.file {
                    fileDiff(open, file)
                } else {
                    detail(open)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .hootPanelGround(transparency: settings?.transparency ?? AppSettings.defaultTransparency)
        .clipShape(RoundedRectangle(cornerRadius: HootGlass.panelRadius, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("commit-panel")
    }

    private var isPushed: Bool {
        guard let open = model.openCommit, case let .loaded(history)? = model.histories[open.repositoryID] else { return true }
        return history.commits.first { $0.hash == open.hash }?.isPushed ?? true
    }

    @ViewBuilder
    private func detail(_ open: OpenCommit) -> some View {
        let shortHash = open.detail?.shortHash ?? String(open.hash.prefix(7))
        CommitHeader(
            shortHash: shortHash,
            isPushed: isPushed,
            webName: isPushed ? open.webRemote?.host.name : nil,
            revert: open.detail.map(model.revertAvailability) ?? .hidden,
            isReverting: model.pending[open.repositoryID] == .action(.revert),
            onCopy: { model.copyCommitHash(open.hash, shortHash: shortHash) },
            onOpenWeb: { model.openCommitOnWeb() },
            onRevert: { model.revertOpenCommit() },
            onClose: { model.closeCommit() }
        )
        separator
        switch open.state {
        case .loading:
            DelayedSpinner(label: "Loading the commit")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case let .failed(message):
            DiffNotice(systemImage: "exclamationmark.triangle", title: "Couldn’t show the commit", detail: message)
        case let .loaded(detail):
            CommitDetailView(
                CommitPresentation.model(detail, isPushed: isPushed),
                focusRequests: model.commitFocusRequests,
                focusedFile: open.lastFile,
                onSelect: { model.showCommitFile($0) },
                onLeave: { model.leaveDiff() },
                notice: {
                    if let error = open.revertError {
                        let copy = ErrorCopy(error, action: .revert)
                        InlineFeedback(.error, title: copy.title, message: copy.message, details: error.technicalDetails)
                            .accessibilityIdentifier("revert-error")
                    }
                    HStack {
                        Spacer()
                        Button("Show in Graph") {
                            model.openGraph(open.repositoryID, selecting: open.hash)
                        }
                        .buttonStyle(.plain)
                        .font(HootType.label.font)
                        .foregroundStyle(HootColor.accentText)
                        .accessibilityIdentifier("show-in-graph")
                    }
                }
            )
            // Another commit starts at the top.
            .id(open.hash)
            .accessibilityIdentifier("commit-detail")
        }
    }

    @ViewBuilder
    private func fileDiff(_ open: OpenCommit, _ file: OpenCommitFile) -> some View {
        let shortHash = open.detail?.shortHash ?? String(open.hash.prefix(7))
        DiffHeader(
            path: file.file.path,
            oldPath: file.file.oldPath,
            status: FileStatus(rawValue: file.file.kind.rawValue) ?? .modified,
            additions: file.file.additions,
            deletions: file.file.deletions,
            openTargets: [],
            onOpen: { _ in },
            onClose: { model.closeCommit() },
            back: (label: "Back to Commit \(shortHash)", action: { model.closeCommitFile() }),
            layout: settings?.diffLayout,
            onToggleLayout: { settings?.toggleDiffLayout() }
        )
        separator
        Group {
            switch file.state {
            case .loading:
                DelayedSpinner(label: "Loading the diff")
            case let .failed(message):
                DiffNotice(systemImage: "exclamationmark.triangle", title: "Couldn’t show the diff", detail: message)
            case let .loaded(diff):
                if let notice = DiffPresentation.notice(diff, CommitPresentation.change(file.file)) {
                    DiffNotice(systemImage: notice.systemImage, title: notice.title, detail: notice.detail)
                } else {
                    DiffView(
                        file.rows,
                        layout: settings?.diffLayout ?? .inline,
                        focusRequests: model.diffFocusRequests,
                        onLeave: { model.leaveDiff() }
                    )
                    .id(file.file.path)
                    .padding(.vertical, HootSpace.s4)
                    .accessibilityIdentifier("diff-lines")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var separator: some View {
        Rectangle()
            .fill(HootColor.separator)
            .frame(height: 0.5)
    }
}
