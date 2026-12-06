import HootCore
import HootDesign
import HootGit
import SwiftUI

/// The expanded repository (spec 6): Changes | History tabs, then Open in….
/// A failed action shows its error inside, next to the actions, so the files stay in reach.
struct RepoWorkspace: View {
    let model: PopoverModel
    let item: RepoItem
    let failure: RepoProblem?
    let focus: FocusState<PopoverFocus?>.Binding
    /// Set once a tab is chosen, so the first tab doesn't slide in as the repository expands.
    @State private var hasSwitched = false

    var body: some View {
        let id = item.id
        VStack(alignment: .leading, spacing: HootSpace.s10) {
            HootSegmentedControl(
                "\(item.repository.displayName) views",
                selection: Binding(
                    get: { model.draft(id).tab },
                    set: { tab in
                        hasSwitched = true
                        model.setTab(tab, for: id)
                    }
                ),
                segments: [
                    HootSegment(
                        .changes,
                        title: "Changes",
                        systemImage: "pencil",
                        badge: item.snapshot.changedFileCount > 0 ? String(item.snapshot.changedFileCount) : nil
                    ),
                    HootSegment(.history, title: "History", systemImage: "clock"),
                ]
            )
            .accessibilityIdentifier("repo-tabs")
            switch model.draft(id).tab {
            case .changes:
                ChangesTab(model: model, item: item, failure: failure, focus: focus)
                    .modifier(PageIn(from: .leading, animated: hasSwitched))
            case .history:
                HistoryTab(model: model, item: item)
                    .modifier(PageIn(from: .trailing, animated: hasSwitched))
            }
            Rectangle()
                .fill(HootColor.separator)
                .frame(height: 0.5)
            OpenInBar(model: model, item: item)
        }
        // On the expanded repository's raised card, which draws the background.
        .padding(.top, HootSpace.s4)
        .padding(.horizontal, HootSpace.s2)
        // Loaded ahead, while Changes shows, so History opens at its full height instead of showing
        // "Loading commits…" and then growing. Reloads when the branch moves: a commit, push, pull or fetch.
        .task(id: HistoryKey(item.snapshot)) { await model.loadHistory(id) }
    }
}

/// Brings a tab's content in like a page: it slides a little from the side its tab is on (Changes
/// from the left, History from the right) as it fades in. Only the content moves: the popover takes
/// the new height at once, and nothing around it shifts. With Reduce Motion it just appears.
private struct PageIn: ViewModifier {
    let edge: HorizontalEdge
    let animated: Bool
    @State private var isShown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(from edge: HorizontalEdge, animated: Bool) {
        self.edge = edge
        self.animated = animated
    }

    func body(content: Content) -> some View {
        let settled = isShown || reduceMotion || !animated
        content
            .opacity(settled ? 1 : 0)
            .offset(x: settled ? 0 : (edge == .leading ? -Self.distance : Self.distance))
            .onAppear {
                withAnimation(HootMotion.animation(HootMotion.expand, reduceMotion: reduceMotion)) {
                    isShown = true
                }
            }
    }

    private static let distance: CGFloat = 16
}

/// The Changes tab: the files, the message, and Commit / Commit & Push (spec 6.3–6.5).
private struct ChangesTab: View {
    let model: PopoverModel
    let item: RepoItem
    let failure: RepoProblem?
    let focus: FocusState<PopoverFocus?>.Binding

    var body: some View {
        let changes = item.snapshot.status?.changes ?? []
        VStack(alignment: .leading, spacing: HootSpace.s10) {
            if let operation = item.snapshot.status?.operationInProgress {
                OperationNotice(model: model, item: item, operation: operation)
            }
            if changes.isEmpty {
                NoChanges(model: model, item: item)
            } else {
                FileList(model: model, item: item, changes: changes)
                CommitMessageField(model: model, item: item, focus: focus)
            }
            if let failure {
                FailureFeedback(model: model, item: item, problem: failure)
            }
            if !changes.isEmpty {
                CommitActions(model: model, item: item)
            }
        }
    }
}

/// Select-all, then one row per file. Very long lists stop at `limit` (Phase 8 tunes this).
private struct FileList: View {
    let model: PopoverModel
    let item: RepoItem
    let changes: [FileChange]
    private let limit = 200

    var body: some View {
        let id = item.id
        let selected = model.selectedChanges(item).count
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: HootSpace.s8) {
                Toggle(isOn: Binding(get: { selected == changes.count }, set: { model.setAllIncluded($0, in: id) })) {
                    Text("Include all files in commit")
                }
                .toggleStyle(HootCheckboxStyle(isMixed: selected > 0 && selected < changes.count))
                .frame(width: 16)
                Text(selectionText(selected: selected))
                    .font(HootType.label.font)
                    .foregroundStyle(HootColor.textSecondary)
                    .accessibilityIdentifier("selection-summary")
            }
            .padding(.horizontal, HootSpace.s6)
            .frame(height: 22)
            ForEach(changes.prefix(limit)) { change in
                FileLine(model: model, id: id, change: change)
            }
            if changes.count > limit {
                Text("and \(OverviewPresentation.countLabel(changes.count - limit, "more file"))")
                    .font(HootType.meta.font)
                    .foregroundStyle(HootColor.textSecondary)
                    .padding(.horizontal, HootSpace.s6)
                    .padding(.top, HootSpace.s4)
            }
        }
        .padding(.horizontal, -HootSpace.s6)
    }

    private func selectionText(selected: Int) -> String {
        let files = OverviewPresentation.countLabel(changes.count, "file")
        return selected == changes.count ? files : "\(selected) of \(files) selected"
    }
}

private struct FileLine: View {
    let model: PopoverModel
    let id: UUID
    let change: FileChange

    var body: some View {
        let editor = model.launcher.editor
        // Submodules are shown, not managed (spec 1.2): their changes are undone inside the submodule.
        let canDiscard = change.submodule == nil
        FileRow(
            FileRowModel(
                path: change.path,
                status: FileStatus(rawValue: change.kind.rawValue) ?? .modified,
                additions: change.submodule == nil ? change.additions : nil,
                deletions: change.submodule == nil ? change.deletions : nil,
                note: change.submodule.map(Self.submoduleNote)
            ),
            isIncluded: Binding(
                get: { model.isIncluded(change, in: id) },
                set: { model.setIncluded($0, change, in: id) }
            ),
            openLabel: editor == nil ? "Show in Finder" : "Open",
            onOpen: { model.openFile(id, change) },
            onDiscard: canDiscard ? { model.discard(id, change) } : nil
        )
        .help(change.submodule.map(Self.submoduleHelp) ?? change.path)
        .contextMenu {
            Button(editor.map { "Open in \($0.name)" } ?? "Open", systemImage: "arrow.up.right.square") {
                model.openFile(id, change)
            }
            Button("Reveal in Finder", systemImage: "folder") { model.revealFile(id, change) }
            Button("Copy Path", systemImage: "doc.on.doc") { model.copyFilePath(id, change) }
            if canDiscard {
                Divider()
                Button("Discard Changes…", systemImage: "arrow.uturn.backward", role: .destructive) {
                    model.discard(id, change)
                }
            }
        }
        .accessibilityIdentifier("file-row-\(change.path)")
    }

    /// Short, so the path keeps its room; the tooltip says what changed.
    static func submoduleNote(_: SubmoduleChange) -> String {
        "submodule"
    }

    static func submoduleHelp(_ submodule: SubmoduleChange) -> String {
        submodule.commitChanged
            ? "This submodule points at a new commit. Committing records it here."
            : "This submodule has changes of its own. Commit them inside the submodule."
    }
}

/// The commit message. Kept per repository; ⌘↩ commits and ⇧⌘↩ commits and pushes (spec 8.4).
private struct CommitMessageField: View {
    let model: PopoverModel
    let item: RepoItem
    let focus: FocusState<PopoverFocus?>.Binding

    var body: some View {
        let id = item.id
        let isFocused = focus.wrappedValue == .commitMessage(id)
        let message = model.draft(id).message
        HStack(alignment: .firstTextBaseline, spacing: HootSpace.s6) {
            TextField(
                "Commit message",
                text: Binding(get: { model.draft(id).message }, set: { model.setMessage($0, for: id) }),
                prompt: Text("Commit message…").foregroundStyle(HootColor.textTertiary),
                axis: .vertical
            )
            .lineLimit(1 ... 4)
            .textFieldStyle(.plain)
            .font(HootType.input.font)
            .foregroundStyle(HootColor.textPrimary)
            .focused(focus, equals: .commitMessage(id))
            .disabled(!model.canStart(item))
            .accessibilityIdentifier("commit-message")
            .onKeyPress(.return, phases: .down) { press in
                guard press.modifiers.contains(.command) else { return .ignored }
                model.commit(id, andPush: press.modifiers.contains(.shift) && CommitActions.canPush(item))
                return .handled
            }
            if !message.isEmpty, isFocused {
                Text("⌘↩")
                    .font(HootType.meta.font)
                    .foregroundStyle(HootColor.textTertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, HootSpace.s8)
        .padding(.vertical, 5)
        .frame(minHeight: 30)
        .background(HootColor.background.opacity(0.7), in: RoundedRectangle(cornerRadius: HootRadius.md, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: HootRadius.md, style: .continuous)
                .strokeBorder(isFocused ? Color.clear : HootColor.controlBorder, lineWidth: 0.5)
        }
        .hootFocusRing(isFocused, cornerRadius: HootRadius.md, inset: 0)
    }
}
