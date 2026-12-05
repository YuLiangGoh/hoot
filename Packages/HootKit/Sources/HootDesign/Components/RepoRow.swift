import SwiftUI

/// What a repository row shows. Built by the feature layer from `RepoItem`.
public struct RepoRowModel: Sendable, Equatable {
    public enum Problem: Sendable, Equatable {
        /// The last operation failed; `title` names it ("Couldn't fetch from origin").
        case error(title: String)
        /// The folder is gone.
        case unavailable
    }

    public var name: String
    public var branch: String
    public var changes: Int
    public var ahead: Int
    public var behind: Int
    public var problem: Problem?
    /// `false` when the branch tracks no remote branch (never pushed, no remote, detached HEAD):
    /// there's nothing to be in sync with.
    public var hasUpstream: Bool
    /// Full path, for the tooltip.
    public var path: String?

    public init(
        name: String,
        branch: String,
        changes: Int = 0,
        ahead: Int = 0,
        behind: Int = 0,
        problem: Problem? = nil,
        hasUpstream: Bool = true,
        path: String? = nil
    ) {
        self.name = name
        self.branch = branch
        self.changes = changes
        self.ahead = ahead
        self.behind = behind
        self.problem = problem
        self.hasUpstream = hasUpstream
        self.path = path
    }

    var isSynced: Bool {
        ahead == 0 && behind == 0
    }

    var isClean: Bool {
        problem == nil && changes == 0 && isSynced
    }

    /// The row's spoken summary, e.g. "track-api, branch main, 4 changed files, 2 commits to push".
    public var accessibilityLabel: String {
        // The branch is unknown until the first status, and for a missing folder.
        var parts = branch.isEmpty ? [name] : [name, "branch \(branch)"]
        switch problem {
        case let .error(title):
            parts.append("error: \(title)")
        case .unavailable:
            parts.append("folder not found")
        case nil:
            parts.append(changes > 0 ? plural(changes, "changed file") : "no local changes")
            if ahead > 0 {
                parts.append(plural(ahead, "commit") + " to push")
            }
            if behind > 0 {
                parts.append(plural(behind, "commit") + " to pull")
            }
            if isSynced {
                parts.append(hasUpstream ? "in sync with origin" : "no upstream branch")
            }
        }
        return parts.joined(separator: ", ")
    }
}

func plural(_ count: Int, _ singular: String) -> String {
    "\(count) \(singular)\(count == 1 ? "" : "s")"
}

/// A repository summarised on two lines: status, name, branch, ahead/behind and local changes.
/// Clicking it expands the repository. The only button inside is Retry or Locate…; everything
/// else (Fetch, Pull, Push, Open in…, Remove) belongs in the context menu.
public struct RepoRow: View {
    let model: RepoRowModel
    let isExpanded: Bool
    /// When set, a spinner and this label ("Pulling…") replace the counts.
    let busyLabel: String?
    let onToggle: () -> Void
    let onRetry: () -> Void
    let onLocate: () -> Void

    @Environment(\.hootForcedInteraction) private var forced
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isFocused: Bool
    @State private var isHovered = false
    /// A click focuses the row too, but the ring is for keyboard focus only (like `:focus-visible`).
    @State private var focusedByPointer = false

    public init(
        _ model: RepoRowModel,
        isExpanded: Bool = false,
        busyLabel: String? = nil,
        onToggle: @escaping () -> Void = {},
        onRetry: @escaping () -> Void = {},
        onLocate: @escaping () -> Void = {}
    ) {
        self.model = model
        self.isExpanded = isExpanded
        self.busyLabel = busyLabel
        self.onToggle = onToggle
        self.onRetry = onRetry
        self.onLocate = onLocate
    }

    public var body: some View {
        HStack(spacing: HootSpace.s8) {
            statusGlyph
                .frame(width: 16, height: 16)
            VStack(alignment: .leading, spacing: 3) {
                Text(model.name)
                    .font(.system(size: 13, weight: nameIsQuiet ? .medium : .semibold))
                    .foregroundStyle(nameIsQuiet ? HootColor.textSecondary : HootColor.textPrimary)
                    .lineLimit(1)
                meta
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            aside
                .fixedSize()
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(HootColor.textTertiary)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .animation(HootMotion.animation(HootMotion.expand, reduceMotion: reduceMotion), value: isExpanded)
                .frame(width: 12)
        }
        .padding(.leading, HootSpace.s6)
        .padding(.trailing, HootSpace.s8)
        .padding(.vertical, HootSpace.s8)
        .frame(minHeight: HootSize.rowHeight)
        .background(background, in: RoundedRectangle(cornerRadius: HootRadius.sm))
        .hootFocusRing((isFocused && !focusedByPointer) || forced == .focus, cornerRadius: HootRadius.sm, inset: 0)
        .contentShape(Rectangle())
        .onTapGesture {
            focusedByPointer = true
            onToggle()
        }
        .onChange(of: isFocused) { _, focused in
            if !focused {
                focusedByPointer = false
            }
        }
        .trackingHover($isHovered)
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(.return) { onToggle(); return .handled }
        .onKeyPress(.space) { onToggle(); return .handled }
        .help(model.path ?? model.name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.accessibilityLabel)
        .accessibilityValue(busyLabel ?? "")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(isExpanded ? "Collapses the repository" : "Expands the repository")
        .accessibilityAction(.default, onToggle)
        .modifier(ProblemAction(problem: model.problem, isBusy: busyLabel != nil, onRetry: onRetry, onLocate: onLocate))
    }

    private var background: Color {
        if isExpanded {
            return HootColor.fillPressed
        }
        return isHovered || forced == .hover ? HootColor.fillHover : .clear
    }

    /// Clean and unavailable repositories are quieter (R11).
    private var nameIsQuiet: Bool {
        model.isClean || model.problem == .unavailable
    }

    @ViewBuilder private var statusGlyph: some View {
        switch model.problem {
        case .error:
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 13))
                .foregroundStyle(HootColor.danger)
        case .unavailable:
            Image(systemName: "folder.badge.questionmark")
                .font(.system(size: 13))
                .foregroundStyle(HootColor.textSecondary)
        case nil:
            StatusDot(model.changes > 0 ? .changed : (model.isSynced ? .clean : .sync))
        }
    }

    private var meta: some View {
        Group {
            switch model.problem {
            case let .error(title):
                Text(title).foregroundStyle(HootColor.danger)
            case .unavailable:
                Text("Folder not found").foregroundStyle(HootColor.textSecondary)
            case nil where model.branch.isEmpty:
                // Not read yet ("Checking…"): keep the line's height, without a bare branch icon.
                Text(" ")
            case nil:
                HStack(spacing: HootSpace.s4) {
                    Image(systemName: "arrow.branch")
                        .font(.system(size: 10))
                    Text(model.branch)
                        .truncationMode(.tail)
                }
                .foregroundStyle(HootColor.textSecondary)
            }
        }
        .font(HootType.meta.font)
        .lineLimit(1)
    }

    @ViewBuilder private var aside: some View {
        if let busyLabel {
            HStack(spacing: HootSpace.s6) {
                HootSpinner()
                Text(busyLabel)
            }
            .font(HootType.meta.font)
            .foregroundStyle(HootColor.textSecondary)
        } else if case .error = model.problem {
            HootButton("Retry", size: .small, action: onRetry)
        } else if model.problem == .unavailable {
            HootButton("Locate…", size: .small, action: onLocate)
        } else {
            VStack(alignment: .trailing, spacing: 3) {
                syncLine
                    .frame(height: 16)
                if model.changes > 0 {
                    Text(plural(model.changes, "change"))
                        .font(HootType.label.font)
                        .foregroundStyle(HootColor.warning)
                } else if !model.isSynced {
                    Text("No changes")
                        .font(HootType.label.font)
                        .foregroundStyle(HootColor.textSecondary)
                }
            }
        }
    }

    @ViewBuilder private var syncLine: some View {
        if model.isSynced, !model.hasUpstream {
            Text("No upstream")
                .font(HootType.meta.font)
                .foregroundStyle(HootColor.textSecondary)
                .help("This branch doesn’t track a remote branch.")
        } else if model.isSynced {
            HStack(spacing: HootSpace.s4) {
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .medium))
                Text("Synced")
            }
            .font(HootType.meta.font)
            .foregroundStyle(HootColor.textSecondary)
        } else {
            // A zero keeps its slot but is hidden, so the arrows line up down the list (R2).
            HStack(spacing: HootSpace.s6) {
                syncCount("arrow.up", model.ahead)
                syncCount("arrow.down", model.behind)
            }
        }
    }

    private func syncCount(_ symbol: String, _ count: Int) -> some View {
        HStack(spacing: 1) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .medium))
            Text(String(count))
        }
        .font(HootType.mono.font)
        .monospacedDigit()
        .foregroundStyle(HootColor.textPrimary)
        .frame(minWidth: 24, alignment: .trailing)
        .opacity(count == 0 ? 0 : 1)
    }

    /// The Retry / Locate… button is inside a single accessibility element, so expose it as an action.
    private struct ProblemAction: ViewModifier {
        let problem: RepoRowModel.Problem?
        let isBusy: Bool
        let onRetry: () -> Void
        let onLocate: () -> Void

        func body(content: Content) -> some View {
            switch (problem, isBusy) {
            case (.error?, false): content.accessibilityAction(named: "Retry", onRetry)
            case (.unavailable?, false): content.accessibilityAction(named: "Locate…", onLocate)
            default: content
            }
        }
    }
}
