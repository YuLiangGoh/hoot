import SwiftUI

/// Every component in every state, Light and Dark side by side, laid out like the design's
/// previews (`doc/Hoot/components/*/preview.html`) so the two can be compared directly.
/// Debug builds open it with the `-HootDesignGallery` launch argument.
public struct HootGallery: View {
    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                ForEach(GallerySection.allCases, id: \.self) { section in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(section.rawValue)
                            .font(.system(size: 15, weight: .semibold))
                            .padding(.horizontal, 16)
                        GallerySectionView(section)
                    }
                }
            }
            .padding(.vertical, 16)
        }
        .frame(minWidth: GallerySectionView.width, minHeight: 600)
    }
}

public enum GallerySection: String, CaseIterable, Sendable {
    case button = "Button"
    case filterChip = "FilterChip"
    case repoRow = "RepoRow"
    case groupHeader = "GroupHeader"
    case fileRow = "FileRow"
    case diffView = "DiffView"
    case commitDetail = "CommitDetail"
    case incoming = "Incoming"
    case branchSwitcher = "BranchSwitcher"
    case stashes = "Stashes"
    case pullRequest = "PullRequest"
    case laneGraph = "LaneGraph"
    case inlineFeedback = "InlineFeedback"
    case menuBarIcon = "MenuBarIcon"
    case owl = "Owl"
}

/// One section, the same width as the design's preview cards (840 px), Light | Dark.
public struct GallerySectionView: View {
    public static let width: CGFloat = 840
    let section: GallerySection

    public init(_ section: GallerySection) {
        self.section = section
    }

    public var body: some View {
        HStack(alignment: .top, spacing: HootSpace.s12) {
            panel(.light)
            panel(.dark)
        }
        .padding(16)
        .frame(width: Self.width, alignment: .topLeading)
    }

    private func panel(_ scheme: ColorScheme) -> some View {
        let listStyle = section == .repoRow || section == .fileRow || section == .groupHeader
        let title = section == .menuBarIcon ? "macOS \(scheme == .light ? "Light" : "Dark") menu bar"
            : (scheme == .light ? "Light" : "Dark")
        return VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(HootType.section.font)
                .foregroundStyle(HootColor.textSecondary)
                .padding(.leading, listStyle ? 6 : 0)
                .padding(.bottom, HootSpace.s8)
            content
        }
        .padding(.vertical, listStyle ? 10 : HootSpace.s14)
        .padding(.horizontal, listStyle ? 8 : HootSpace.s14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(HootColor.background, in: RoundedRectangle(cornerRadius: HootRadius.md))
        .overlay(RoundedRectangle(cornerRadius: HootRadius.md).strokeBorder(HootColor.popoverBorder, lineWidth: 0.5))
        .foregroundStyle(HootColor.textPrimary)
        .environment(\.colorScheme, scheme)
    }

    @ViewBuilder private var content: some View {
        switch section {
        case .button: ButtonGallery()
        case .filterChip: FilterChipGallery()
        case .repoRow: RepoRowGallery()
        case .groupHeader: GroupHeaderGallery()
        case .fileRow: FileRowGallery()
        case .diffView: DiffGallery()
        case .commitDetail: CommitDetailGallery()
        case .incoming: IncomingGallery()
        case .branchSwitcher: BranchSwitcherGallery()
        case .stashes: StashGallery()
        case .pullRequest: PullRequestGallery()
        case .laneGraph: GraphGallery()
        case .inlineFeedback: FeedbackGallery()
        case .menuBarIcon: MenuBarGallery()
        case .owl: OwlGallery()
        }
    }
}

// MARK: - Sections

struct Caption: View {
    let text: String
    var first = false
    var compact = false

    init(_ text: String, first: Bool = false, compact: Bool = false) {
        self.text = text
        self.first = first
        self.compact = compact
    }

    var body: some View {
        Text(text)
            .font(HootType.meta.font)
            .foregroundStyle(HootColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, first ? 0 : (compact ? 8 : HootSpace.s12))
            .padding(.bottom, compact ? 2 : HootSpace.s6)
            .padding(.leading, compact ? 6 : 0)
    }
}

private struct ButtonGallery: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Caption("Action bar (Changes tab): one primary, the rest quieter", first: true)
            HStack(spacing: HootSpace.s8) {
                HootButton("Commit", size: .large) {}
                HootButton("Commit & Push", systemImage: "arrow.up", kind: .primary) {}
                Spacer(minLength: 0)
                HootButton("Pull 3", systemImage: "arrow.down", kind: .plain) {}
            }
            Caption("Primary: default · hover · pressed · loading · disabled")
            FlowLayout(spacing: HootSpace.s8) {
                HootButton("Commit & Push", kind: .primary) {}
                HootButton("Hover", kind: .primary) {}.hootForcedInteraction(.hover)
                HootButton("Pressed", kind: .primary) {}.hootForcedInteraction(.pressed)
                HootButton("Commit & Push", kind: .primary, loadingTitle: "Pushing…") {}
                HootButton("Commit & Push", kind: .primary) {}.disabled(true)
            }
            Caption("Secondary · plain · destructive")
            FlowLayout(spacing: HootSpace.s8) {
                HootButton("Commit") {}
                HootButton("Hover") {}.hootForcedInteraction(.hover)
                HootButton("Commit") {}.disabled(true)
                HootButton("Pull", systemImage: "arrow.down", kind: .plain) {}
                HootButton("Discard…", kind: .danger) {}
            }
            Caption("Icon buttons (header): default · hover · busy · focus")
            FlowLayout(spacing: HootSpace.s8) {
                HootButton(systemImage: "arrow.clockwise", label: "Refresh") {}
                HootButton(systemImage: "gearshape", label: "Settings") {}.hootForcedInteraction(.hover)
                HootButton(systemImage: "arrow.clockwise", label: "Refreshing", isSpinning: true) {}
                HootButton(systemImage: "arrow.clockwise", label: "Refresh") {}.hootForcedInteraction(.focus)
                HootButton("Retry", size: .small) {}
                HootButton("Locate…", size: .small) {}
            }
        }
    }
}

private struct FilterChipGallery: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Caption("Filter row (All selected)", first: true)
            HStack(spacing: HootSpace.s6) {
                FilterChip("All", isSelected: true) {}
                FilterChip("Changed", count: 2, isSelected: false) {}
                FilterChip("Needs push", count: 3, isSelected: false) {}
                FilterChip("Needs pull", count: 2, isSelected: false) {}
            }
            Caption("States: default · hover · selected · keyboard focus · empty count")
            FlowLayout(spacing: HootSpace.s6) {
                FilterChip("Changed", count: 2, isSelected: false) {}
                FilterChip("Changed", count: 2, isSelected: false) {}.hootForcedInteraction(.hover)
                FilterChip("Changed", count: 2, isSelected: true) {}
                FilterChip("Changed", count: 2, isSelected: false) {}.hootForcedInteraction(.focus)
                FilterChip("Needs pull", count: 0, isSelected: false) {}
            }
        }
    }
}

private struct RepoRowGallery: View {
    private struct Example {
        let caption: String
        let model: RepoRowModel
        var expanded = false
        var busy: String?
        var interaction: HootInteraction?
    }

    private let examples: [Example] = [
        Example(caption: "Error", model: RepoRowModel(
            name: "data-pipeline", branch: "develop", problem: .error(title: "Couldn't fetch from origin")
        )),
        Example(caption: "Unavailable", model: RepoRowModel(
            name: "old-prototype", branch: "main", problem: .unavailable, path: "~/code/old-prototype"
        )),
        Example(caption: "Changed + ahead", model: RepoRowModel(name: "track-api", branch: "main", changes: 4, ahead: 2)),
        Example(caption: "Changed only", model: RepoRowModel(name: "design-tokens", branch: "main", changes: 7)),
        Example(caption: "Ahead", model: RepoRowModel(name: "billing-service", branch: "main", ahead: 3)),
        Example(caption: "Behind", model: RepoRowModel(name: "web-frontend", branch: "feat/login-redesign", behind: 3)),
        Example(caption: "Ahead + behind", model: RepoRowModel(name: "mobile-app", branch: "release/2.4", ahead: 1, behind: 2)),
        Example(caption: "Clean + synced (quieter)", model: RepoRowModel(name: "infra", branch: "main")),
        Example(caption: "Pinned", model: RepoRowModel(name: "billing-service", branch: "main", ahead: 3, isPinned: true)),
        Example(
            caption: "Origin not reachable",
            model: RepoRowModel(name: "work-api", branch: "main", changes: 2, isPinned: true, unreachableRemote: "origin")
        ),
        Example(
            caption: "Operation in progress",
            model: RepoRowModel(name: "docs-site", branch: "main", behind: 1),
            busy: "Pulling…"
        ),
        Example(
            caption: "Hover · long name and branch truncate",
            model: RepoRowModel(
                name: "customer-portal-frontend-monorepo",
                branch: "feature/JIRA-2817-billing-address-autocomplete",
                changes: 12
            ),
            interaction: .hover
        ),
        Example(
            caption: "Expanded",
            model: RepoRowModel(name: "track-api", branch: "main", changes: 4, ahead: 2),
            expanded: true
        ),
        Example(
            caption: "Keyboard focus",
            model: RepoRowModel(name: "web-frontend", branch: "feat/login-redesign", behind: 3),
            interaction: .focus
        ),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(examples.enumerated()), id: \.offset) { index, example in
                Caption(example.caption, first: index == 0, compact: true)
                RepoRow(example.model, isExpanded: example.expanded, busyLabel: example.busy)
                    .hootForcedInteraction(example.interaction)
            }
        }
    }
}

private struct FileRowGallery: View {
    private struct Example {
        let model: FileRowModel
        var included = true
        var hover = false
    }

    private let files: [Example] = [
        Example(model: FileRowModel(path: "src/routes/user.ts", status: .modified, additions: 12, deletions: 3)),
        Example(model: FileRowModel(path: "src/db/schema.sql", status: .modified, additions: 4, deletions: 0)),
        Example(model: FileRowModel(path: "src/utils/date.ts", status: .added, additions: 40)),
        Example(model: FileRowModel(path: "old/legacy.js", status: .deleted, deletions: 88)),
        Example(model: FileRowModel(path: "scripts/seed-local.sh", status: .untracked)),
        Example(model: FileRowModel(path: "README.md", status: .modified, additions: 2, deletions: 1), included: false),
        Example(model: FileRowModel(
            path: "packages/api-client/src/generated/endpoints/billing/invoices.ts",
            status: .modified, additions: 118, deletions: 64
        )),
        Example(model: FileRowModel(path: "src/middleware/auth.ts", status: .modified, additions: 9, deletions: 2), hover: true),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Caption(
                "Modified · Modified · Added · Deleted · Untracked · unchecked (left out of the commit) · "
                    + "long path (directory truncates, filename kept) · hover (Open, Discard)",
                first: true, compact: true
            )
            VStack(spacing: HootSpace.s2) {
                ForEach(files, id: \.model.path) { file in
                    FileRow(
                        file.model,
                        isIncluded: .constant(file.included),
                        openLabel: "Open in VS Code",
                        onOpen: {},
                        onDiscard: {}
                    )
                    .hootForcedInteraction(file.hover ? .hover : nil)
                }
            }
        }
    }
}

private struct FeedbackGallery: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Caption("Success (compact, auto-dismisses after 3 s)", first: true)
            InlineFeedback(.success, message: "Pushed 2 commits to `origin/main`.", compact: true)
            Caption("Info")
            InlineFeedback(.info, message: "3 incoming commits on `origin/feat/login-redesign`.", compact: true)
            Caption("Warning")
            InlineFeedback(
                .warning,
                title: "Pull may change files you’re editing",
                message: "2 incoming commits touch files with uncommitted changes."
            ) {
                HootButton("Pull anyway", size: .small) {}
                HootButton("Cancel", kind: .plain, size: .small) {}
            }
            Caption("Error, with recovery and technical details")
            InlineFeedback(
                .error,
                title: "Couldn’t fetch from origin",
                message: "GitHub rejected your SSH key. Check that the key is loaded with `ssh-add`, then try again.",
                details: "$ git fetch origin\ngit@github.com: Permission denied (publickey).\n"
                    + "fatal: Could not read from remote repository."
            ) {
                HootButton("Retry", size: .small) {}
                HootButton("Open in Terminal", kind: .plain, size: .small) {}
            }
        }
    }
}

private struct MenuBarGallery: View {
    private struct Example {
        let state: OwlState
        var count: String?
        let label: String
    }

    private let states = [
        Example(state: .awake, count: "11", label: "Uncommitted changes · icon + count"),
        Example(state: .asleep, label: "All clean and synced"),
        Example(state: .awake, label: "Uncommitted changes"),
        Example(state: .push, label: "Commits to push"),
        Example(state: .pull, label: "Commits to pull"),
        Example(state: .error, label: "Error (auth, conflict)"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Three per row: six side by side don't fit half of 840 px (the HTML preview overflows its card).
            let columns = Array(repeating: GridItem(.flexible(), spacing: 6, alignment: .top), count: 3)
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(Array(states.enumerated()), id: \.offset) { index, item in
                    VStack(spacing: 8) {
                        HStack(spacing: 4) {
                            OwlIcon(item.state)
                            if let count = item.count {
                                Text(count).font(.system(size: 13, weight: .medium)).monospacedDigit().fixedSize()
                            }
                        }
                        .padding(.horizontal, 6)
                        .frame(height: 22)
                        .background(index == 0 ? HootColor.fillPressed : .clear, in: RoundedRectangle(cornerRadius: 5))
                        Text(item.label)
                            .font(HootType.meta.font)
                            .foregroundStyle(HootColor.textSecondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(EdgeInsets(top: 10, leading: 4, bottom: 8, trailing: 4))
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(6)
            .background(HootColor.surfaceSecondary, in: RoundedRectangle(cornerRadius: 8))
            Caption(
                "First item: pressed (popover open). The menu bar follows macOS appearance, not Hoot’s own setting."
            )
            .padding(.top, -2)
        }
    }
}
