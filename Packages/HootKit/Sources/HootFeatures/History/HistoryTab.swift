import HootCore
import HootDesign
import HootGit
import SwiftUI

/// The History tab (spec 7.1): the last 20 commits as a plain list, newest first. Unpushed
/// commits are highlighted and a marker shows where the upstream branch is. No graph: that's v2.
struct HistoryTab: View {
    let model: PopoverModel
    let item: RepoItem

    var body: some View {
        let id = item.id
        VStack(alignment: .leading, spacing: HootSpace.s8) {
            HStack(spacing: HootSpace.s6) {
                Text(HistoryPresentation.summary(item.snapshot.status?.branch))
                    .font(HootType.meta.font)
                    .foregroundStyle(HootColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("history-summary")
                Spacer(minLength: 0)
                SyncButtons(model: model, item: item, prominentOnly: false)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // `RepoWorkspace` loads the history, before this tab shows.
    }

    @ViewBuilder private var content: some View {
        switch model.histories[item.id] {
        case nil, .loading:
            HStack(spacing: HootSpace.s6) {
                ProgressView().controlSize(.small)
                Text("Loading commits…")
                    .font(HootType.meta.font)
                    .foregroundStyle(HootColor.textSecondary)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
        case let .failed(error):
            InlineFeedback(
                .error,
                title: "Couldn’t read the history",
                message: "Git couldn’t list this repository’s commits.",
                details: error.technicalDetails
            ) {
                HootButton("Retry", size: .small) {
                    Task { await model.loadHistory(item.id) }
                }
            }
            .accessibilityIdentifier("history-error")
        case let .loaded(history) where history.commits.isEmpty:
            VStack(spacing: HootSpace.s2) {
                Text("No commits yet")
                    .font(HootType.body.font.weight(.medium))
                    .foregroundStyle(HootColor.textPrimary)
                Text("Make the first commit from the Changes tab.")
                    .font(HootType.meta.font)
                    .foregroundStyle(HootColor.textSecondary)
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("history-empty")
        case let .loaded(history):
            CommitList(model: model, history: history, behind: item.snapshot.behind)
        }
    }
}

private struct CommitList: View {
    let model: PopoverModel
    let history: RepoHistory
    let behind: Int

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            VStack(alignment: .leading, spacing: 0) {
                ForEach(HistoryPresentation.rows(history, behind: behind)) { row in
                    switch row {
                    case let .commit(commit):
                        CommitLine(model: model, commit: commit, now: context.date)
                    case let .marker(upstream, incoming):
                        UpstreamMarker(upstream: upstream, incoming: incoming)
                    }
                }
                if history.commits.count >= PopoverModel.historyLimit {
                    Text("Showing the last \(PopoverModel.historyLimit) commits.")
                        .font(HootType.meta.font)
                        .foregroundStyle(HootColor.textTertiary)
                        .padding(.horizontal, HootSpace.s6)
                        .padding(.top, HootSpace.s6)
                }
            }
            .padding(.horizontal, -HootSpace.s6)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Commits")
            .accessibilityIdentifier("commit-list")
        }
    }
}

/// One commit: a dot, the subject, author and hash, and its age. Unpushed commits get the
/// accent dot, a tinted row and a "Not pushed" label, so the state doesn't rely on colour alone.
private struct CommitLine: View {
    let model: PopoverModel
    let commit: Commit
    let now: Date
    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: HootSpace.s8) {
            dot
            VStack(alignment: .leading, spacing: 1) {
                Text(commit.subject)
                    .font(HootType.body.font)
                    .foregroundStyle(HootColor.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                HStack(spacing: HootSpace.s4) {
                    Text(commit.authorName)
                        .lineLimit(1)
                    Text("·").accessibilityHidden(true)
                    Text(commit.shortHash)
                        .font(HootType.mono.font)
                    if !commit.isPushed {
                        Text("Not pushed")
                            .font(HootType.label.font)
                            .foregroundStyle(HootColor.accentText)
                    }
                }
                .font(HootType.meta.font)
                .foregroundStyle(HootColor.textSecondary)
            }
            Spacer(minLength: HootSpace.s6)
            Text(HistoryPresentation.age(commit.date, now: now))
                .font(HootType.meta.font.monospacedDigit())
                .foregroundStyle(HootColor.textSecondary)
        }
        .padding(.horizontal, HootSpace.s6)
        .padding(.vertical, HootSpace.s4)
        .background(background, in: RoundedRectangle(cornerRadius: HootRadius.xs))
        .contentShape(Rectangle())
        .trackingHover($isHovered)
        .help(tooltip)
        .contextMenu {
            Button("Copy Commit Hash", systemImage: "doc.on.doc") { model.copyCommitHash(commit) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HistoryPresentation.accessibilityLabel(commit, now: now))
        .accessibilityAddTraits(.isStaticText)
        .accessibilityAction(named: "Copy Commit Hash") { model.copyCommitHash(commit) }
        .accessibilityIdentifier("commit-row-\(commit.shortHash)")
    }

    private var tooltip: String {
        let date = commit.date.formatted(date: .abbreviated, time: .shortened)
        return "\(commit.subject)\n\(commit.shortHash) · \(commit.authorName) · \(date)"
    }

    private var dot: some View {
        Circle()
            .fill(commit.isPushed ? Color.clear : HootColor.accent)
            .strokeBorder(commit.isPushed ? HootColor.textTertiary : HootColor.accent, lineWidth: 1.5)
            .frame(width: 8, height: 8)
            // Sit on the subject's baseline rather than the row's centre.
            .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 0.5 }
            .accessibilityHidden(true)
    }

    private var background: Color {
        if isHovered {
            return HootColor.fillHover
        }
        return commit.isPushed ? .clear : HootColor.accentFill
    }
}

/// "origin/main" between the commits only you have and the ones the remote has too. When the
/// remote has commits you haven't pulled, it shows how many ("↓ 3").
private struct UpstreamMarker: View {
    let upstream: String
    let incoming: Int

    var body: some View {
        HStack(spacing: HootSpace.s6) {
            HStack(spacing: HootSpace.s4) {
                Image(systemName: "cloud")
                    .font(.system(size: 9, weight: .semibold))
                Text(upstream)
                    .font(HootType.mono.font)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if incoming > 0 {
                    Text("↓\(incoming)")
                        .font(HootType.label.font.monospacedDigit())
                }
            }
            .foregroundStyle(HootColor.textSecondary)
            .padding(.horizontal, HootSpace.s6)
            .frame(height: 18)
            .background(HootColor.neutralFill, in: Capsule())
            .layoutPriority(1)
            Rectangle()
                .fill(HootColor.separator)
                .frame(height: 0.5)
                .frame(minWidth: HootSpace.s16)
        }
        .padding(.horizontal, HootSpace.s6)
        .padding(.vertical, HootSpace.s4)
        .help(description)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(description)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityIdentifier("upstream-marker")
    }

    private var description: String {
        guard incoming > 0 else { return "\(upstream) is here. Commits above it aren’t pushed yet." }
        let commits = OverviewPresentation.countLabel(incoming, "commit")
        return "\(upstream) has \(commits) you don’t have yet. Commits below this line are on it too."
    }
}
