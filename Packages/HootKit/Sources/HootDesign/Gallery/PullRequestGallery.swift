import SwiftUI

/// Pull request badges (Phase 20): every headline, the expanded row with one, and the collapsed
/// row's failing-checks glyph.
struct PullRequestGallery: View {
    static let badges: [PullRequestBadgeModel] = [
        .request("#128", title: "Redesign the login page", checks: .failing, review: .changesRequested),
        .request("#131", title: "Cache avatars", review: .changesRequested),
        .request("!57", title: "Release 2.4", state: .draft, checks: .running, noun: "merge request"),
        .request("#140", title: "Add search", checks: .running),
        .request("#141", title: "Retry uploads", review: .reviewRequired),
        .request("#42", title: "Dark mode tokens", checks: .passing, review: .approved),
        .request("#99", title: "Bump dependencies", checks: .passing),
        .request("#100", title: "Spike"),
        .request("!12", title: "Getting started guide", state: .merged, checks: .passing, noun: "merge request"),
        .request("#7", title: "Old idea", state: .closed),
        PullRequestBadgeModel(content: .unavailable(reason: "GitHub rejected the token. It may have expired or been revoked.")),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Caption("Badge: every headline, most urgent first, then hovered", first: true)
            FlowLayout(spacing: HootSpace.s6) {
                ForEach(Array(Self.badges.enumerated()), id: \.offset) { _, badge in
                    PullRequestBadge(badge)
                }
                PullRequestBadge(Self.badges[0]).hootForcedInteraction(.hover)
            }
            Caption("Expanded repository: beside the tabs, where its state fits in words")
            HStack(spacing: HootSpace.s8) {
                HootSegmentedControl(
                    "web-frontend views",
                    selection: .constant(0),
                    segments: [
                        HootSegment(0, title: "Changes", systemImage: "pencil"),
                        HootSegment(1, title: "History", systemImage: "clock"),
                    ]
                )
                .layoutPriority(1)
                Spacer(minLength: 0)
                PullRequestBadge(Self.badges[0])
            }
            .frame(width: 356)
            Caption("Collapsed: only failing checks show, as a glyph beside the name")
            VStack(spacing: HootSpace.s2) {
                RepoRow(RepoRowModel(name: "web-frontend", branch: "feat/login-redesign", behind: 3, pullRequest: Self.badges[0]))
                RepoRow(RepoRowModel(name: "design-tokens", branch: "feat/dark", changes: 2, pullRequest: Self.badges[5]))
            }
        }
    }
}
