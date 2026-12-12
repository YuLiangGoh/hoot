import HootDesign
import HootGit
import SwiftUI

/// Centre pane of the full graph window: lane graph, ref badges, commit subject, author, date and short hash.
struct GraphListView: View {
    let model: GraphModel

    var body: some View {
        Group {
            if model.isLoading, model.commits.isEmpty {
                VStack(spacing: HootSpace.s8) {
                    ProgressView().controlSize(.small)
                    Text("Loading commits…")
                        .font(HootType.meta.font)
                        .foregroundStyle(HootColor.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = model.error, model.commits.isEmpty {
                InlineFeedback(
                    .error,
                    title: "Couldn’t read the history",
                    message: "Git couldn’t list this repository’s commits.",
                    details: error.technicalDetails
                ) {
                    HootButton("Retry", size: .small) {
                        Task { await model.refresh() }
                    }
                }
                .padding(HootSpace.s16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.commits.isEmpty {
                VStack(spacing: HootSpace.s4) {
                    Text(model.isShowingAllRefs ? "No commits yet" : "No branches or tags selected")
                        .font(HootType.emptyTitle.font)
                        .foregroundStyle(HootColor.textPrimary)
                    Text(
                        model.isShowingAllRefs
                            ? "Make the first commit from the Changes tab."
                            : "Select at least one branch or tag in the sidebar."
                    )
                    .font(HootType.body.font)
                    .foregroundStyle(HootColor.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("graph-empty")
            } else {
                commitList
            }
        }
        .frame(minWidth: 420, idealWidth: 640, maxWidth: .infinity, maxHeight: .infinity)
        .layoutPriority(1)
        .background(HootColor.background)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("graph-list")
    }

    private var commitList: some View {
        let clampedColumns = min(model.columns, FullGraphLaneCell.maxInlineLanes)
        let needsHorizontalScroll = model.columns > FullGraphLaneCell.maxInlineLanes
        let graphColumnWidth = FullGraphLaneCell.width(columns: clampedColumns)

        return TimelineView(.periodic(from: .now, by: 60)) { context in
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(model.commits.enumerated()), id: \.element.hash) { index, commit in
                            if index < model.layoutRows.count {
                                let row = model.layoutRows[index]
                                let incoming = index > 0 ? model.layoutRows[index - 1].lines : []
                                GraphCommitRow(
                                    commit: commit,
                                    row: row,
                                    incomingLines: incoming,
                                    columns: model.columns,
                                    graphColumnWidth: graphColumnWidth,
                                    needsHorizontalScroll: needsHorizontalScroll,
                                    refs: model.refsByCommit[commit.hash] ?? [],
                                    isHead: model.graphRefs.headCommit == commit.hash,
                                    isSelected: model.selectedHash == commit.hash,
                                    isSearchMatch: model.searchMatchHashes.contains(commit.hash),
                                    now: context.date,
                                    accessibilityLabel: model.accessibilityLabel(for: commit, now: context.date),
                                    mergeTitle: { model.mergeMenuTitle(for: $0) },
                                    onSelect: { model.selectCommit(commit.hash) },
                                    onMerge: { model.openMerge($0) }
                                )
                                .id(commit.hash)
                                .onAppear {
                                    model.loadMoreIfNeeded(currentIndex: index)
                                }
                            }
                        }

                        if model.isLoadingMore {
                            HStack(spacing: HootSpace.s6) {
                                ProgressView().controlSize(.small)
                                Text("Loading more commits…")
                                    .font(HootType.meta.font)
                                    .foregroundStyle(HootColor.textSecondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 32)
                        }
                    }
                }
                .onChange(of: model.scrollTarget) { _, target in
                    guard let target else { return }
                    withAnimation(.easeOut(duration: HootMotion.expand)) {
                        proxy.scrollTo(target, anchor: .center)
                    }
                }
            }
        }
    }
}

private struct GraphCommitRow: View {
    let commit: Commit
    let row: LaneLayout.Row
    let incomingLines: [LaneLayout.Line]
    let columns: Int
    let graphColumnWidth: CGFloat
    let needsHorizontalScroll: Bool
    let refs: [GraphRef]
    let isHead: Bool
    let isSelected: Bool
    let isSearchMatch: Bool
    let now: Date
    let accessibilityLabel: String
    /// "Merge “x” into main…" for a badge's branch, `nil` when it can't be merged (Phase 22).
    let mergeTitle: (GraphRef) -> String?
    let onSelect: () -> Void
    let onMerge: (GraphRef) -> Void

    @State private var isHovered = false

    /// The refs on this commit that can be merged, with their menu titles.
    private var mergeable: [(ref: GraphRef, title: String)] {
        refs.compactMap { ref in mergeTitle(ref).map { (ref, $0) } }
    }

    var body: some View {
        HStack(spacing: HootSpace.s8) {
            graphLane
            HStack(spacing: HootSpace.s6) {
                ForEach(refs.prefix(4)) { ref in
                    GraphRefBadge(name: ref.name, style: badgeStyle(for: ref))
                        .contextMenu {
                            if let title = mergeTitle(ref) {
                                Button(title, systemImage: "arrow.triangle.merge") { onMerge(ref) }
                            }
                        }
                }
                if refs.count > 4 {
                    GraphRefBadge(name: "+\(refs.count - 4)", style: .localBranch)
                }
                if isSearchMatch {
                    // A symbol as well as the tint: colour alone never carries state.
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(HootColor.textSecondary)
                        .accessibilityHidden(true)
                }
                Text(commit.subject)
                    .font(HootType.path.font.weight(isHead ? .semibold : .regular))
                    .foregroundStyle(HootColor.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(commit.authorName)
                .font(HootType.meta.font)
                .foregroundStyle(HootColor.textSecondary)
                .lineLimit(1)
                .frame(maxWidth: 110, alignment: .trailing)

            Text(HistoryPresentation.age(commit.date, now: now))
                .font(HootType.meta.font)
                .foregroundStyle(HootColor.textSecondary)
                .lineLimit(1)
                // Room for "29 Nov" as well as "now" and "3h".
                .frame(width: 56, alignment: .trailing)

            Text(commit.shortHash)
                .font(HootType.mono.font)
                .foregroundStyle(HootColor.textSecondary)
                .lineLimit(1)
                .frame(width: 58, alignment: .trailing)
        }
        .padding(.horizontal, HootSpace.s12)
        .frame(height: FullGraphLaneCell.rowHeight)
        .background(rowBackground)
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isSearchMatch ? accessibilityLabel + ", search match" : accessibilityLabel)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityActions {
            ForEach(mergeable, id: \.ref.id) { item in
                Button(item.title) { onMerge(item.ref) }
            }
        }
        .accessibilityIdentifier("graph-commit-\(commit.shortHash)")
    }

    @ViewBuilder
    private var graphLane: some View {
        let cell = FullGraphLaneCell(
            row: row,
            incomingLines: incomingLines,
            columns: columns,
            isHead: isHead,
            isSelected: isSelected
        )
        if needsHorizontalScroll {
            ScrollView(.horizontal, showsIndicators: false) {
                cell
            }
            .frame(width: graphColumnWidth, height: FullGraphLaneCell.rowHeight)
        } else {
            cell
        }
    }

    private var rowBackground: Color {
        if isSelected {
            return HootColor.accentFill
        }
        if isSearchMatch {
            return HootColor.fillPressed
        }
        if isHovered {
            return HootColor.fillHover
        }
        return Color.clear
    }

    private func badgeStyle(for ref: GraphRef) -> GraphRefBadge.Style {
        if ref.isHead {
            return .head
        }
        switch ref.kind {
        case .localBranch: return .localBranch
        case .remoteBranch: return .remoteBranch
        case .tag: return .tag
        }
    }
}
