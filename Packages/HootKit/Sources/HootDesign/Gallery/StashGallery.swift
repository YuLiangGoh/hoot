import SwiftUI

struct StashGallery: View {
    private let first = StashRowModel(
        ref: "stash@{0}",
        hash: "a1b2c3d",
        message: "WIP login form validation",
        branch: "feat/login",
        age: "5m ago"
    )
    private let second = StashRowModel(
        ref: "stash@{1}",
        hash: "e4f5a6b",
        message: "Spike new cache key format",
        branch: "main",
        age: "2h ago"
    )

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Caption("Disclosure header: folded · expanded", first: true)
            VStack(spacing: HootSpace.s4) {
                StashDisclosureHeader(count: 2, isExpanded: false)
                StashDisclosureHeader(count: 2, isExpanded: true)
            }

            Caption("Stash rows: default · hovered (Pop, Apply, Drop…) · selected (diff open)")
            VStack(spacing: HootSpace.s2) {
                StashRow(second)
                StashRow(first).hootForcedInteraction(.hover)
                StashRow(first, isSelected: true)
            }
            .padding(HootSpace.s4)
            .background(HootColor.surfaceSecondary, in: RoundedRectangle(cornerRadius: HootRadius.sm))

            Caption("Side panel header")
            StashHeader(ref: "stash@{0}")
                .background(HootColor.surface, in: RoundedRectangle(cornerRadius: HootRadius.sm))
                .overlay(RoundedRectangle(cornerRadius: HootRadius.sm).strokeBorder(HootColor.separator, lineWidth: 0.5))
        }
    }
}
