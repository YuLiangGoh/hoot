import SwiftUI

/// Incoming commits (Phase 13): folded and unfolded disclosure in Changes (including diverged
/// pull strategy notes), and incoming rows set apart above the upstream marker in History.
struct IncomingGallery: View {
    private static let commits = [
        IncomingCommitModel(
            hash: "a1b2c3d4",
            shortHash: "a1b2c3d",
            subject: "Polish login error copy",
            authorName: "Ada Lovelace",
            age: "12m"
        ),
        IncomingCommitModel(
            hash: "e5f6a7b8",
            shortHash: "e5f6a7b",
            subject: "Add passwordless sign-in route",
            authorName: "Grace Hopper",
            age: "1h"
        ),
        IncomingCommitModel(
            hash: "c9d0e1f2",
            shortHash: "c9d0e1f",
            subject: "Update session cookie expiry",
            authorName: "Ada Lovelace",
            age: "3h"
        ),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Caption("Changes tab: folded by default, and with diverged pull notes", first: true)
            VStack(alignment: .leading, spacing: HootSpace.s6) {
                IncomingDisclosureHeader(count: 3, isExpanded: false)
                    .background(
                        HootColor.infoFill.opacity(IncomingCommitRow.containerTintOpacity),
                        in: RoundedRectangle(cornerRadius: HootRadius.sm)
                    )
                IncomingDisclosureHeader(count: 2, isExpanded: false, pullNote: "Pull will rebase")
                    .background(
                        HootColor.infoFill.opacity(IncomingCommitRow.containerTintOpacity),
                        in: RoundedRectangle(cornerRadius: HootRadius.sm)
                    )
                IncomingDisclosureHeader(count: 2, isExpanded: false, pullNote: "Set pull.rebase", pullNoteIsWarning: true)
                    .background(
                        HootColor.infoFill.opacity(IncomingCommitRow.containerTintOpacity),
                        in: RoundedRectangle(cornerRadius: HootRadius.sm)
                    )
            }

            Caption("Changes tab: unfolded list with selection, hover and overflow count")
            VStack(alignment: .leading, spacing: 0) {
                IncomingDisclosureHeader(count: 24, isExpanded: true, pullNote: "Pull will merge")
                VStack(alignment: .leading, spacing: 0) {
                    IncomingCommitRow(Self.commits[0], isSelected: true, showsTag: false)
                    IncomingCommitRow(Self.commits[1], showsTag: false)
                        .hootForcedInteraction(.hover)
                    IncomingCommitRow(Self.commits[2], showsTag: false)
                    Text("and 21 more")
                        .font(HootType.meta.font)
                        .foregroundStyle(HootColor.textSecondary)
                        .padding(.horizontal, HootSpace.s6)
                        .padding(.vertical, HootSpace.s4)
                }
                .padding(.horizontal, HootSpace.s4)
                .padding(.bottom, HootSpace.s4)
            }
            .background(
                HootColor.infoFill.opacity(IncomingCommitRow.containerTintOpacity),
                in: RoundedRectangle(cornerRadius: HootRadius.sm)
            )
            .overlay(
                RoundedRectangle(cornerRadius: HootRadius.sm)
                    .strokeBorder(HootColor.info.opacity(0.2), lineWidth: 0.5)
            )

            Caption("History tab: incoming commits set apart above the upstream marker, with keyboard focus")
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: HootSpace.s4) {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(HootColor.info)
                    Text("3 incoming on origin/main")
                        .font(HootType.meta.font.weight(.medium))
                        .foregroundStyle(HootColor.textSecondary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, HootSpace.s6)
                .padding(.top, HootSpace.s6)
                .padding(.bottom, HootSpace.s2)
                IncomingCommitRow(Self.commits[0], showsTag: true)
                    .hootForcedInteraction(.focus)
                IncomingCommitRow(Self.commits[1], showsTag: true)
            }
            .padding(.bottom, HootSpace.s4)
            .background(
                HootColor.infoFill.opacity(IncomingCommitRow.containerTintOpacity),
                in: RoundedRectangle(cornerRadius: HootRadius.sm)
            )
            .overlay(
                RoundedRectangle(cornerRadius: HootRadius.sm)
                    .strokeBorder(HootColor.info.opacity(0.2), lineWidth: 0.5)
            )
        }
    }
}
