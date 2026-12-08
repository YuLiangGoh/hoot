import SwiftUI

/// What the side panel shows about a commit (Phase 12). Built by the feature layer from Git's
/// `CommitDetail`; plain text here, so the gallery can show it without Git.
public struct CommitDetailModel: Sendable, Equatable {
    public var shortHash: String
    public var subject: String
    /// The message after the subject. Empty if none.
    public var body: String
    /// "Ada Lovelace", with the email in the tooltip.
    public var author: String
    public var authorEmail: String
    /// "7 Dec 2026 at 14:03"
    public var date: String
    /// "Committed by Grace Hopper on 8 Dec 2026 at 09:12", when someone else committed it.
    public var committer: String?
    /// "Merge of feature/x into main", for a merge commit.
    public var mergeNote: String?
    /// No remote has it yet: says so beside the hash, since it changes what Revert means for others.
    public var isPushed: Bool
    public var files: [FileRowModel]
    /// Files past the list's limit: "and 120 more files".
    public var moreFiles: Int

    public init(
        shortHash: String,
        subject: String,
        body: String = "",
        author: String,
        authorEmail: String = "",
        date: String,
        committer: String? = nil,
        mergeNote: String? = nil,
        isPushed: Bool = true,
        files: [FileRowModel],
        moreFiles: Int = 0
    ) {
        self.shortHash = shortHash
        self.subject = subject
        self.body = body
        self.author = author
        self.authorEmail = authorEmail
        self.date = date
        self.committer = committer
        self.mergeNote = mergeNote
        self.isPushed = isPushed
        self.files = files
        self.moreFiles = moreFiles
    }

    /// "3 files changed"
    var filesTitle: String {
        let count = files.count + moreFiles
        return "\(count) \(count == 1 ? "file" : "files") changed"
    }

    var additions: Int {
        files.reduce(0) { $0 + ($1.additions ?? 0) }
    }

    var deletions: Int {
        files.reduce(0) { $0 + ($1.deletions ?? 0) }
    }
}

/// Whether Revert… shows, and if it can't run now, why (its tooltip).
public enum RevertAvailability: Sendable, Equatable {
    case available
    case unavailable(reason: String)
    /// Not offered: a merge commit.
    case hidden
}

/// The side panel's header over a commit: its short hash (with Copy), whether it's pushed, then
/// Open on GitHub, Revert… and Close.
public struct CommitHeader: View {
    let shortHash: String
    let isPushed: Bool
    /// "GitHub", "GitLab", "Bitbucket"; `nil` hides Open on….
    let webName: String?
    let revert: RevertAvailability
    let isReverting: Bool
    let onCopy: () -> Void
    let onOpenWeb: () -> Void
    let onRevert: () -> Void
    let onClose: () -> Void

    public init(
        shortHash: String,
        isPushed: Bool,
        webName: String?,
        revert: RevertAvailability,
        isReverting: Bool = false,
        onCopy: @escaping () -> Void,
        onOpenWeb: @escaping () -> Void,
        onRevert: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.shortHash = shortHash
        self.isPushed = isPushed
        self.webName = webName
        self.revert = revert
        self.isReverting = isReverting
        self.onCopy = onCopy
        self.onOpenWeb = onOpenWeb
        self.onRevert = onRevert
        self.onClose = onClose
    }

    public var body: some View {
        HStack(spacing: HootSpace.s8) {
            Image(systemName: "smallcircle.filled.circle")
                .font(.system(size: 13))
                .foregroundStyle(isPushed ? HootColor.textSecondary : HootColor.accent)
                .accessibilityHidden(true)
            HStack(spacing: HootSpace.s2) {
                Text("Commit")
                    .font(HootType.repoName.font)
                    .foregroundStyle(HootColor.textPrimary)
                Text(shortHash)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(HootColor.textPrimary)
                    .textSelection(.enabled)
                    .padding(.leading, HootSpace.s2)
                HootButton(systemImage: "doc.on.doc", label: "Copy Commit Hash", action: onCopy)
                    .accessibilityIdentifier("copy-commit-hash")
            }
            .fixedSize()
            .layoutPriority(1)
            if !isPushed {
                Text("Not pushed")
                    .font(HootType.label.font)
                    .foregroundStyle(HootColor.accentText)
                    .padding(.horizontal, HootSpace.s6)
                    .frame(height: 18)
                    .background(HootColor.accentFill, in: Capsule())
                    .fixedSize()
            }
            Spacer(minLength: HootSpace.s8)
            if let webName {
                HootButton(systemImage: "safari", label: "Open on \(webName)", action: onOpenWeb)
                    .accessibilityIdentifier("open-on-web")
            }
            revertButton
            HootButton(systemImage: "xmark", label: "Close Commit", action: onClose)
                .accessibilityIdentifier("close-commit")
        }
        .padding(.leading, HootSpace.s14)
        .padding(.trailing, HootSpace.s8)
        .padding(.vertical, HootSpace.s10)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var revertButton: some View {
        switch revert {
        case .hidden:
            EmptyView()
        case .available:
            HootButton(
                "Revert…",
                size: .small,
                loadingTitle: isReverting ? "Reverting…" : nil,
                loadingActivity: .commit,
                action: onRevert
            )
            .fixedSize()
            .help("Make a new commit that undoes this one")
            .accessibilityIdentifier("revert-commit")
        case let .unavailable(reason):
            HootButton(
                "Revert…",
                size: .small,
                loadingTitle: isReverting ? "Reverting…" : nil,
                loadingActivity: .commit,
                action: onRevert
            )
            .fixedSize()
            .disabled(true)
            .help(reason)
            .accessibilityHint(reason)
            .accessibilityIdentifier("revert-commit")
        }
    }
}

/// A commit's message, who made it and when, and the files it changed. A click on a file, or Space
/// or Return on it, shows its diff (`onSelect`); ↑ and ↓ move between files; ⇧Tab leaves (`onLeave`).
public struct CommitDetailView<Notice: View>: View {
    let model: CommitDetailModel
    let focusRequests: Int
    let focusedFile: String?
    let onSelect: (String) -> Void
    let onLeave: () -> Void
    let notice: Notice
    @FocusState private var focus: String?

    /// - Parameters:
    ///   - focusRequests: Each change focuses a file: `focusedFile`, or the first.
    ///   - focusedFile: The file to focus first: the one whose diff was just closed.
    ///   - notice: Shown under the message: a revert that failed.
    public init(
        _ model: CommitDetailModel,
        focusRequests: Int = 0,
        focusedFile: String? = nil,
        onSelect: @escaping (String) -> Void = { _ in },
        onLeave: @escaping () -> Void = {},
        @ViewBuilder notice: () -> Notice = { EmptyView() }
    ) {
        self.model = model
        self.focusRequests = focusRequests
        self.focusedFile = focusedFile
        self.onSelect = onSelect
        self.onLeave = onLeave
        self.notice = notice()
    }

    public var body: some View {
        ScrollViewReader { scroller in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    CommitMessage(model: model)
                        .padding(.horizontal, HootSpace.s14)
                        .padding(.top, HootSpace.s12)
                    notice
                        .padding(.horizontal, HootSpace.s14)
                        .padding(.top, HootSpace.s10)
                    filesHeader
                        .padding(.horizontal, HootSpace.s14)
                        .padding(.top, HootSpace.s16)
                        .padding(.bottom, HootSpace.s4)
                    ForEach(model.files) { file in
                        CommitFileRow(file, isFocused: focus == file.path) { select(file.path) }
                            .focusable()
                            .focused($focus, equals: file.path)
                            .focusEffectDisabled()
                            .id(file.path)
                            .padding(.horizontal, HootSpace.s8)
                            .accessibilityIdentifier("commit-file-\(file.path)")
                    }
                    if model.moreFiles > 0 {
                        Text("and \(model.moreFiles) more \(model.moreFiles == 1 ? "file" : "files")")
                            .font(HootType.meta.font)
                            .foregroundStyle(HootColor.textSecondary)
                            .padding(.horizontal, HootSpace.s14)
                            .padding(.top, HootSpace.s6)
                    }
                }
                .padding(.bottom, HootSpace.s12)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Commit details")
            }
            .onChange(of: focus) { _, path in
                if let path {
                    scroller.scrollTo(path)
                }
            }
        }
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            moveFocus(by: press.key == .upArrow ? -1 : 1)
        }
        .onKeyPress(keys: [.space, .return]) { _ in
            guard let focus else { return .ignored }
            onSelect(focus)
            return .handled
        }
        // ⇧Tab arrives as a tab with ⇧, or as the back-tab character.
        .onKeyPress(keys: [.tab, KeyEquivalent("\u{19}")]) { press in
            guard press.key != .tab || press.modifiers.contains(.shift) else { return .ignored }
            onLeave()
            return .handled
        }
        .onChange(of: focusRequests, initial: focusRequests > 0) {
            focus = focusedFile.flatMap { path in model.files.contains { $0.path == path } ? path : nil } ?? model.files.first?
                .path
        }
    }

    private func select(_ path: String) {
        focus = path
        onSelect(path)
    }

    private func moveFocus(by offset: Int) -> KeyPress.Result {
        guard let focus, let index = model.files.firstIndex(where: { $0.path == focus }) else { return .ignored }
        let next = index + offset
        guard model.files.indices.contains(next) else { return .handled }
        self.focus = model.files[next].path
        return .handled
    }

    private var filesHeader: some View {
        HStack(spacing: HootSpace.s6) {
            Text(model.filesTitle)
                .font(HootType.section.font)
                .foregroundStyle(HootColor.textSecondary)
            Spacer(minLength: 0)
            HStack(spacing: HootSpace.s6) {
                if model.additions > 0 {
                    Text("+\(model.additions)").foregroundStyle(HootColor.success)
                }
                if model.deletions > 0 {
                    Text("−\(model.deletions)").foregroundStyle(HootColor.danger)
                }
            }
            .font(HootType.mono.font)
            .monospacedDigit()
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Subject, body, then author, date, committer and what a merge joined.
private struct CommitMessage: View {
    let model: CommitDetailModel

    var body: some View {
        VStack(alignment: .leading, spacing: HootSpace.s8) {
            Text(model.subject)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(HootColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityLabel(model.subject)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("commit-subject")
            if !model.body.isEmpty {
                Text(model.body)
                    .font(HootType.body.font)
                    .foregroundStyle(HootColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityLabel(model.body)
                    .accessibilityIdentifier("commit-body")
            }
            VStack(alignment: .leading, spacing: HootSpace.s2) {
                HStack(spacing: HootSpace.s4) {
                    Text(model.author)
                        .foregroundStyle(HootColor.textPrimary)
                        .help(model.authorEmail)
                    Text("·").accessibilityHidden(true)
                    Text(model.date)
                }
                if let committer = model.committer {
                    Text(committer)
                }
                if let mergeNote = model.mergeNote {
                    Label(mergeNote, systemImage: "arrow.triangle.merge")
                        .labelStyle(MetaLabelStyle())
                }
            }
            .font(HootType.meta.font)
            .foregroundStyle(HootColor.textSecondary)
            .padding(.top, HootSpace.s2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private struct MetaLabelStyle: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: HootSpace.s4) {
                configuration.icon.font(.system(size: 10))
                configuration.title
            }
        }
    }
}
