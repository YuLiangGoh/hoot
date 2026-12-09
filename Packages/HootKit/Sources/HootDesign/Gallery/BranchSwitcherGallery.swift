import SwiftUI

/// Branch switcher states (Phase 14): the branch button in the expanded header (default, hover,
/// open, detached, disabled), branch rows (current, local, remote-only, hover, focus), and
/// the inline New Branch… form.
struct BranchSwitcherGallery: View {
    private static let rows = [
        BranchRowModel(name: "main", isCurrent: true, age: "5m"),
        BranchRowModel(name: "feat/rate-limit", age: "2h"),
        BranchRowModel(name: "fix/auth-header-timeout-handling", age: "3d"),
        BranchRowModel(name: "origin/chore/deps", isRemote: true, age: "1d"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Caption("Header branch button: default · hover · open · detached · disabled", first: true)
            FlowLayout(spacing: HootSpace.s6) {
                BranchButton(title: "main")
                BranchButton(title: "main").hootForcedInteraction(.hover)
                BranchButton(title: "main", isOpen: true)
                BranchButton(title: "Detached at a1b2c3d", isDetached: true)
                BranchButton(title: "main · merging", disabledReason: "Finish the merge first.")
            }

            Caption("Branch rows: current · local · hover · remote-only · focus")
            VStack(alignment: .leading, spacing: 2) {
                BranchRow(Self.rows[0])
                BranchRow(Self.rows[1])
                BranchRow(Self.rows[2]).hootForcedInteraction(.hover)
                BranchRow(Self.rows[3]).hootForcedInteraction(.focus)
            }
            .padding(HootSpace.s6)
            .background(HootColor.surface, in: RoundedRectangle(cornerRadius: HootRadius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: HootRadius.md, style: .continuous)
                    .strokeBorder(HootColor.separator, lineWidth: 0.5)
            )
        }
    }
}
