import SwiftUI

/// Group headings (Phase 10): open with the count, collapsed with the summary, hover and focus.
struct GroupHeaderGallery: View {
    private struct Example {
        let caption: String
        let model: GroupHeaderModel
        var collapsed = false
        var interaction: HootInteraction?
    }

    private let examples: [Example] = [
        Example(caption: "Open", model: GroupHeaderModel(name: "Work", count: 4)),
        Example(
            caption: "Collapsed · says what’s hidden",
            model: GroupHeaderModel(name: "Personal", count: 2, summary: "1 with changes"),
            collapsed: true
        ),
        Example(
            caption: "Collapsed · all clean",
            model: GroupHeaderModel(name: "Archive", count: 6, summary: "All up to date"),
            collapsed: true
        ),
        Example(caption: "Hover", model: GroupHeaderModel(name: "Work", count: 4), interaction: .hover),
        Example(caption: "Keyboard focus", model: GroupHeaderModel(name: "Work", count: 4), interaction: .focus),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(examples.enumerated()), id: \.offset) { index, example in
                Caption(example.caption, first: index == 0, compact: true)
                GroupHeader(example.model, isCollapsed: example.collapsed)
                    .hootForcedInteraction(example.interaction)
            }
        }
    }
}
