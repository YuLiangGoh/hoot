import SwiftUI

/// One Overview filter (All, Changed, Needs push, Needs pull): a segment of the glass filter track.
/// Exactly one in a group is selected, raised above the track. Every chip except All shows a count
/// (R4); a count of 0 stays enabled.
public struct FilterChip: View {
    let title: String
    /// What's shown, when the segment is too narrow for the title ("Push" for "Needs push").
    let shortTitle: String?
    let count: Int?
    let isSelected: Bool
    let action: () -> Void

    @FocusState private var isFocused: Bool
    @Environment(\.hootForcedInteraction) private var forced
    @State private var isHovered = false

    public init(
        _ title: String,
        shortTitle: String? = nil,
        count: Int? = nil,
        isSelected: Bool,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.shortTitle = shortTitle
        self.count = count
        self.isSelected = isSelected
        self.action = action
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        Button(action: action) {
            HStack(spacing: HootSpace.s4) {
                Text(shortTitle ?? title)
                    .font(.system(size: 12, weight: .semibold))
                if let count {
                    Text(String(count))
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .opacity(0.6)
                }
            }
            .lineLimit(1)
            .fixedSize() // chips never truncate or wrap
            .foregroundStyle(isSelected ? HootColor.textPrimary : HootColor.textSecondary)
            .padding(.horizontal, HootSpace.s8)
            .frame(maxWidth: .infinity)
            .frame(height: 26)
            .background {
                if isSelected {
                    Color.clear.hootGlass(.raised, cornerRadius: 7)
                } else if isHovered || forced == .hover {
                    shape.fill(HootColor.fillHover)
                }
            }
            .contentShape(shape)
            .hootFocusRing(isFocused || forced == .focus, cornerRadius: 7)
        }
        .buttonStyle(.plain)
        .focused($isFocused)
        .focusEffectDisabled()
        .trackingHover($isHovered)
        .accessibilityLabel(count.map { "\(title), \($0)" } ?? title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
