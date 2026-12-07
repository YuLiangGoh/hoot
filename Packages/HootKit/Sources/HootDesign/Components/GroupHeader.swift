import SwiftUI

/// What a group's heading shows. Built by the feature layer from a `RepoSection`.
public struct GroupHeaderModel: Sendable, Equatable {
    public var name: String
    public var count: Int
    /// The state of the group's repositories in words ("2 with changes, 1 to push"), shown while
    /// collapsed so nothing is hidden silently.
    public var summary: String

    public init(name: String, count: Int, summary: String = "") {
        self.name = name
        self.count = count
        self.summary = summary
    }

    public var countText: String {
        count == 1 ? "1 repository" : "\(count) repositories"
    }

    public func accessibilityLabel(isCollapsed: Bool) -> String {
        var parts = [name, countText]
        if isCollapsed, !summary.isEmpty {
            parts.append(summary)
        }
        return parts.joined(separator: ", ")
    }
}

/// A group's heading in the popover (spec 5.5): a small section title with a disclosure chevron.
/// It looks like a heading, not a row, so collapsing a group reads differently from expanding a
/// repository.
public struct GroupHeader: View {
    let model: GroupHeaderModel
    let isCollapsed: Bool
    let onToggle: () -> Void

    @Environment(\.hootForcedInteraction) private var forced
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isFocused: Bool
    @State private var isHovered = false
    @State private var focusedByPointer = false

    public init(_ model: GroupHeaderModel, isCollapsed: Bool, onToggle: @escaping () -> Void = {}) {
        self.model = model
        self.isCollapsed = isCollapsed
        self.onToggle = onToggle
    }

    public var body: some View {
        HStack(spacing: HootSpace.s4) {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .bold))
                .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                .animation(HootMotion.animation(HootMotion.hover, reduceMotion: reduceMotion), value: isCollapsed)
                .frame(width: 10)
            Text(model.name)
                .hootText(HootType.section)
                .foregroundStyle(HootColor.textSecondary)
                .lineLimit(1)
            Text(isCollapsed && !model.summary.isEmpty ? model.summary : "\(model.count)")
                .hootText(HootType.meta)
                .foregroundStyle(HootColor.textTertiary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .foregroundStyle(HootColor.textSecondary)
        .padding(.horizontal, HootSpace.s6)
        .frame(height: 24)
        .background(
            isHovered || forced == .hover ? HootColor.fillHover : .clear,
            in: RoundedRectangle(cornerRadius: HootRadius.md, style: .continuous)
        )
        .hootFocusRing((isFocused && !focusedByPointer) || forced == .focus, cornerRadius: HootRadius.md, inset: 0)
        .contentShape(Rectangle())
        .onTapGesture {
            focusedByPointer = true
            onToggle()
        }
        .onChange(of: isFocused) { _, focused in
            if !focused {
                focusedByPointer = false
            }
        }
        .trackingHover($isHovered)
        .help(isCollapsed ? "Show \(model.name)" : "Hide \(model.name)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.accessibilityLabel(isCollapsed: isCollapsed))
        .accessibilityAddTraits([.isHeader, .isButton])
        .accessibilityValue(isCollapsed ? "collapsed" : "expanded")
        .accessibilityHint(isCollapsed ? "Shows the group's repositories" : "Hides the group's repositories")
        .accessibilityAction(.default, onToggle)
        // After the accessibility element is made, so the element VoiceOver reads is the one
        // that takes focus (and reports it): otherwise focus moves to a view it can't see.
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(.return) { onToggle(); return .handled }
        .onKeyPress(.space) { onToggle(); return .handled }
    }
}
