import SwiftUI

/// One Overview filter (All, Changed, Needs push, Needs pull). Exactly one in a group is selected.
/// Every chip except All shows a count (R4); a count of 0 stays enabled.
public struct FilterChip: View {
    let title: String
    let count: Int?
    let isSelected: Bool
    let action: () -> Void

    @FocusState private var isFocused: Bool
    @Environment(\.hootForcedInteraction) private var forced
    @State private var isHovered = false

    public init(_ title: String, count: Int? = nil, isSelected: Bool, action: @escaping () -> Void) {
        self.title = title
        self.count = count
        self.isSelected = isSelected
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: HootSpace.s4) {
                Text(title)
                    .font(HootType.label.font)
                if let count {
                    Text(String(count))
                        .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                        .foregroundStyle(isSelected ? HootColor.accentText : HootColor.textSecondary)
                }
            }
            .lineLimit(1)
            .fixedSize() // chips never truncate or wrap
            .foregroundStyle(isSelected ? HootColor.accentText : HootColor.textPrimary)
            .padding(.horizontal, HootSpace.s10)
            .frame(height: 24)
            .background(isSelected ? HootColor.accentFill : HootColor.surfaceSecondary, in: Capsule())
            .overlay(Capsule().fill((isHovered || forced == .hover) && !isSelected ? HootColor.fillHover : .clear))
            .overlay(Capsule().strokeBorder(isSelected ? HootColor.accentText.opacity(0.35) : .clear, lineWidth: 0.5))
            .contentShape(Capsule())
            .hootFocusRing(isFocused || forced == .focus, cornerRadius: 12)
        }
        .buttonStyle(.plain)
        .focused($isFocused)
        .focusEffectDisabled()
        .trackingHover($isHovered)
        .accessibilityLabel(count.map { "\(title), \($0)" } ?? title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
