import SwiftUI

/// The lane graph beside History's commits (Phase 16), one case per layout: linear, a merge,
/// nested merges, criss-cross, octopus, more lanes than fit (folded), a list that stops before
/// the lines end (truncated), and a branch diverged from its upstream.
struct GraphGallery: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Caption("Linear: two unpushed commits on the branch’s own line", first: true)
            GraphCase([
                GalleryCommit("c3<c2", "Add user date utils", .unpushed),
                GalleryCommit("c2<c1", "Fix schema migration", .unpushed),
                GalleryCommit("c1<c0", "Bump dependencies", .pushed),
                GalleryCommit("c0", "Initial commit", .pushed),
            ])
            Caption("One merge: a feature branch merged into main")
            GraphCase([
                GalleryCommit("m<b f", "Merge branch ‘feature/login’", .pushed),
                GalleryCommit("f<a", "Add passwordless sign-in route", .pushed),
                GalleryCommit("b<a", "Update session cookie expiry", .pushed),
                GalleryCommit("a<z", "Polish login error copy", .pushed),
            ])
            Caption("Nested merges")
            GraphCase([
                GalleryCommit("m1<a x", "Merge branch ‘release/2.4’", .pushed),
                GalleryCommit("x<x1 y", "Merge branch ‘hotfix/tokens’ into release/2.4", .pushed),
                GalleryCommit("y<b", "Rotate signing tokens", .pushed),
                GalleryCommit("x1<b", "Prepare release notes", .pushed),
                GalleryCommit("a<b", "Tidy logging", .pushed),
                GalleryCommit("b<z", "Add audit trail", .pushed),
            ])
            Caption("Criss-cross: two merges of the same pair")
            GraphCase([
                GalleryCommit("m<p q", "Merge branch ‘sync’", .pushed),
                GalleryCommit("p<c d", "Merge d into c", .pushed),
                GalleryCommit("q<d c", "Merge c into d", .pushed),
                GalleryCommit("c<r", "Change on c", .pushed),
                GalleryCommit("d<r", "Change on d", .pushed),
                GalleryCommit("r<z", "Common base", .pushed),
            ])
            Caption("Octopus merge of three branches")
            GraphCase([
                GalleryCommit("o<a b c", "Merge branches ‘docs’, ‘lint’ and ‘ci’", .pushed),
                GalleryCommit("c<r", "Run tests on Linux too", .pushed),
                GalleryCommit("b<r", "Enable strict lint", .pushed),
                GalleryCommit("a<r", "Document the release process", .pushed),
                GalleryCommit("r<z", "Cut 0.6.0", .pushed),
            ])
            Caption("More than four lanes: the rest fold into a dashed “…” lane")
            GraphCase([
                GalleryCommit("o<a b c d e f", "Merge six dependency updates", .pushed),
                GalleryCommit("f<r", "Bump swift-format", .pushed),
                GalleryCommit("e<r", "Bump swiftlint", .pushed),
                GalleryCommit("d<r", "Bump xcodegen", .pushed),
                GalleryCommit("c<r", "Bump actions/checkout", .pushed),
                GalleryCommit("b<r", "Bump git", .pushed),
                GalleryCommit("a<r", "Bump Sparkle", .pushed),
                GalleryCommit("r<z", "Cut 0.6.0", .pushed),
            ])
            Caption("Truncated: lines continue past the last commit shown")
            GraphCase([
                GalleryCommit("m<b f", "Merge branch ‘feature/search’", .pushed),
                GalleryCommit("f<f0", "Highlight matches", .pushed),
                GalleryCommit("b<a", "Faster status polling", .pushed),
            ])
            Caption("Diverged: incoming commits in their own lane, meeting at the shared commit")
            DivergedCase()
            Caption("Full graph window: unfolded coloured lanes and ref badges")
            FullGraphWindowCase()
        }
    }
}

/// "b<a" is commit `b` with parent `a`.
private struct GalleryCommit {
    let id: String
    let parents: [String]
    let subject: String
    let style: CommitDot.Style

    init(_ spec: String, _ subject: String, _ style: CommitDot.Style) {
        let parts = spec.split(separator: "<", maxSplits: 1)
        id = String(parts[0])
        parents = parts.count > 1 ? parts[1].split(separator: " ").map(String.init) : []
        self.subject = subject
        self.style = style
    }
}

/// A short history drawn as History draws it.
private struct GraphCase: View {
    let commits: [GalleryCommit]
    let layout: LaneLayout

    init(_ commits: [GalleryCommit]) {
        self.commits = commits
        layout = LaneLayout(commits.map { LaneLayout.Commit(id: $0.id, parents: $0.parents) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(commits, id: \.id) { commit in
                GalleryCommitRow(
                    id: commit.id,
                    subject: commit.subject,
                    style: commit.style,
                    merge: commit.parents.count > 1,
                    lane: layout.placement(commit.id)
                )
            }
        }
        .graphLanes(layout)
        .padding(.horizontal, -HootSpace.s6)
    }
}

private struct DivergedCase: View {
    private static let layout = LaneLayout([
        LaneLayout.Commit(id: "u1", parents: ["u2"]),
        LaneLayout.Commit(id: "u2", parents: ["base"]),
        LaneLayout.Commit(id: "i1", parents: ["i2"]),
        LaneLayout.Commit(id: "i2", parents: ["base"]),
        LaneLayout.Commit(id: "base", parents: ["older"]),
        LaneLayout.Commit(id: "older", parents: ["z"]),
    ], mainTip: "u1")

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            GalleryCommitRow(id: "u1", subject: "Add user date utils", style: .unpushed, lane: Self.layout.placement("u1"))
            GalleryCommitRow(id: "u2", subject: "Fix schema migration", style: .unpushed, lane: Self.layout.placement("u2"))
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: HootSpace.s4) {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(HootColor.info)
                    Text("2 incoming on origin/main")
                        .font(HootType.meta.font.weight(.medium))
                        .foregroundStyle(HootColor.textSecondary)
                }
                .padding(.leading, HootSpace.s6 + Self.layout.gutter)
                .padding(.trailing, HootSpace.s6)
                .padding(.top, HootSpace.s6)
                .padding(.bottom, HootSpace.s2)
                IncomingCommitRow(
                    IncomingCommitModel(
                        hash: "i1",
                        shortHash: "a1b2c3d",
                        subject: "Polish login error copy",
                        authorName: "Ada Lovelace",
                        age: "12m"
                    ),
                    lane: Self.layout.placement("i1")
                )
                IncomingCommitRow(
                    IncomingCommitModel(
                        hash: "i2",
                        shortHash: "e5f6a7b",
                        subject: "Add passwordless sign-in route",
                        authorName: "Grace Hopper",
                        age: "1h"
                    ),
                    lane: Self.layout.placement("i2")
                )
            }
            .padding(.bottom, HootSpace.s4)
            .background(
                HootColor.infoFill.opacity(IncomingCommitRow.containerTintOpacity),
                in: RoundedRectangle(cornerRadius: HootRadius.sm)
            )
            .overlay(RoundedRectangle(cornerRadius: HootRadius.sm).strokeBorder(HootColor.info.opacity(0.2), lineWidth: 0.5))
            .padding(.vertical, HootSpace.s2)
            HStack(spacing: HootSpace.s6) {
                Text("origin/main ↓2")
                    .font(HootType.mono.font)
                    .foregroundStyle(HootColor.textSecondary)
                    .padding(.horizontal, HootSpace.s6)
                    .frame(height: 18)
                    .background(HootColor.neutralFill, in: Capsule())
                Rectangle().fill(HootColor.separator).frame(height: 0.5)
            }
            .padding(.leading, HootSpace.s6 + Self.layout.gutter)
            .padding(.trailing, HootSpace.s6)
            .padding(.vertical, HootSpace.s4)
            GalleryCommitRow(id: "base", subject: "Bump dependencies", style: .pushed, lane: Self.layout.placement("base"))
            GalleryCommitRow(id: "older", subject: "Initial schema", style: .pushed, lane: Self.layout.placement("older"))
        }
        .graphLanes(Self.layout)
        .padding(.horizontal, -HootSpace.s6)
    }
}

/// Laid out like History's commit row.
private struct GalleryCommitRow: View {
    let id: String
    let subject: String
    let style: CommitDot.Style
    var merge = false
    let lane: GraphLane.Placement?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: HootSpace.s8) {
            Group {
                if let lane {
                    GraphLaneNode(id: id, placement: lane, style: style)
                } else {
                    CommitDot(style)
                }
            }
            .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 0.5 }
            VStack(alignment: .leading, spacing: 1) {
                Text(subject)
                    .font(HootType.body.font)
                    .foregroundStyle(HootColor.textPrimary)
                    .lineLimit(1)
                HStack(spacing: HootSpace.s4) {
                    Text("Ada Lovelace")
                    Text("·")
                    Text(id)
                        .font(HootType.mono.font)
                    if style == .unpushed {
                        Text("Not pushed")
                            .font(HootType.label.font)
                            .foregroundStyle(HootColor.accentText)
                    }
                }
                .font(HootType.meta.font)
                .foregroundStyle(HootColor.textSecondary)
            }
            Spacer(minLength: HootSpace.s6)
            Text("2d")
                .font(HootType.meta.font.monospacedDigit())
                .foregroundStyle(HootColor.textSecondary)
        }
        .padding(.horizontal, HootSpace.s6)
        .padding(.vertical, HootSpace.s4)
        .background(style == .unpushed ? HootColor.accentFill : .clear, in: RoundedRectangle(cornerRadius: HootRadius.xs))
    }
}

/// Preview of the full graph window's unfolded coloured lanes and ref badges (Phase 19).
private struct FullGraphWindowCase: View {
    private let commits = [
        GalleryCommit("o<a b c", "Merge branches ‘docs’, ‘lint’ and ‘ci’", .pushed),
        GalleryCommit("c<r", "Run tests on Linux too", .pushed),
        GalleryCommit("b<r", "Enable strict lint", .pushed),
        GalleryCommit("a<r", "Document the release process", .pushed),
        GalleryCommit("r<z", "Cut 0.9.0", .pushed),
    ]

    var body: some View {
        var builder = LaneLayout.Builder(mainTip: "o")
        builder.append(contentsOf: commits.map { LaneLayout.Commit(id: $0.id, parents: $0.parents) })
        let rows = builder.rows
        let columns = max(builder.columns, 1)

        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(commits.enumerated()), id: \.element.id) { index, commit in
                let row = rows[index]
                let incoming = index > 0 ? rows[index - 1].lines : []
                HStack(spacing: HootSpace.s6) {
                    FullGraphLaneCell(
                        row: row,
                        incomingLines: incoming,
                        columns: columns,
                        isHead: index == 0,
                        isSelected: index == 0
                    )
                    if index == 0 {
                        GraphRefBadge(name: "main", style: .head)
                        GraphRefBadge(name: "origin/main", style: .remoteBranch)
                    } else if index == 4 {
                        GraphRefBadge(name: "v0.9.0", style: .tag)
                    }
                    Text(commit.subject)
                        .font(HootType.path.font)
                        .foregroundStyle(HootColor.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, HootSpace.s6)
                .background(index == 0 ? HootColor.accentFill : Color.clear)
            }
        }
        .padding(.vertical, HootSpace.s4)
        .background(HootColor.background, in: RoundedRectangle(cornerRadius: HootRadius.sm))
    }
}
