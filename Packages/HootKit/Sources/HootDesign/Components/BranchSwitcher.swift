import SwiftUI

/// One branch row's display data (Phase 14), plain text so `HootDesign` stays independent of `HootGit`.
public struct BranchRowModel: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let isCurrent: Bool
    public let isRemote: Bool
    public let age: String
    public let tooltip: String
    public let accessibilityLabel: String

    public init(
        id: String? = nil,
        name: String,
        isCurrent: Bool = false,
        isRemote: Bool = false,
        age: String = "",
        tooltip: String = "",
        accessibilityLabel: String = ""
    ) {
        self.id = id ?? (isRemote ? "remote:\(name)" : "local:\(name)")
        self.name = name
        self.isCurrent = isCurrent
        self.isRemote = isRemote
        self.age = age
        self.tooltip = tooltip.isEmpty ? name : tooltip
        if accessibilityLabel.isEmpty {
            var parts = [name]
            if isCurrent {
                parts.append("current branch")
            } else if isRemote {
                parts.append("remote branch")
            }
            if !age.isEmpty {
                parts.append(age)
            }
            self.accessibilityLabel = parts.joined(separator: ", ")
        } else {
            self.accessibilityLabel = accessibilityLabel
        }
    }
}

/// The clickable branch pill in an expanded repository's header (Phase 14).
public struct BranchButton: View {
    let title: String
    let isOpen: Bool
    let isDetached: Bool
    let disabledReason: String?
    let onTap: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.hootForcedInteraction) private var forced
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isFocused: Bool
    @State private var isHovered = false
    @State private var focusedByPointer = false

    public init(
        title: String,
        isOpen: Bool = false,
        isDetached: Bool = false,
        disabledReason: String? = nil,
        onTap: @escaping () -> Void = {}
    ) {
        self.title = title
        self.isOpen = isOpen
        self.isDetached = isDetached
        self.disabledReason = disabledReason
        self.onTap = onTap
    }

    private var active: Bool {
        isEnabled && disabledReason == nil
    }

    private var hovered: Bool {
        active && (isHovered || forced == .hover)
    }

    public var body: some View {
        Button {
            guard active else { return }
            focusedByPointer = true
            onTap()
        } label: {
            HStack(spacing: HootSpace.s4) {
                Image(systemName: isDetached ? "tag" : "arrow.branch")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(iconColor)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: 11, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
                    .animation(HootMotion.animation(HootMotion.hover, reduceMotion: reduceMotion), value: isOpen)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, HootSpace.s6)
            .frame(height: 20)
            .background(fill, in: RoundedRectangle(cornerRadius: HootRadius.sm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: HootRadius.sm, style: .continuous)
                    .strokeBorder(border, lineWidth: 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: HootRadius.sm, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!active)
        .hootFocusRing((isFocused && !focusedByPointer) || forced == .focus, cornerRadius: HootRadius.sm, inset: 0)
        .focused($isFocused)
        .focusEffectDisabled()
        .onChange(of: isFocused) { _, focused in
            if !focused {
                focusedByPointer = false
            }
        }
        .trackingHover($isHovered)
        .help(disabledReason ?? (isOpen ? "Close branch switcher" : "Switch branch (⌘B)"))
        .accessibilityLabel(isDetached ? title : "Branch \(title)")
        .accessibilityHint(disabledReason ?? (isOpen ? "Closes the branch switcher" : "Opens the branch switcher"))
        .accessibilityIdentifier("branch-button")
    }

    private var foreground: Color {
        if !active {
            return HootColor.disabled
        }
        if isOpen {
            return HootColor.accentText
        }
        return hovered ? HootColor.textPrimary : HootColor.textSecondary
    }

    private var iconColor: Color {
        if !active {
            return HootColor.disabled
        }
        if isOpen {
            return HootColor.accentText
        }
        return isDetached ? HootColor.warning : HootColor.textSecondary
    }

    private var fill: Color {
        if isOpen {
            return HootColor.accentFill
        }
        if hovered {
            return HootColor.fillHover
        }
        return HootColor.surface.opacity(0.65)
    }

    private var border: Color {
        if isOpen {
            return HootColor.accent.opacity(0.35)
        }
        return active ? HootColor.controlBorder : HootColor.separator
    }
}

/// One branch item inside the branch switcher list (Phase 14).
public struct BranchRow: View {
    let model: BranchRowModel
    let onSelect: () -> Void
    /// "Merge “x” into main…" (Phase 22): the context menu, ⌥-click and ⌥↩. `nil` for the current branch.
    let merge: (title: String, action: () -> Void)?

    @Environment(\.hootForcedInteraction) private var forced
    @FocusState private var isFocused: Bool
    @State private var isHovered = false
    @State private var focusedByPointer = false

    public init(
        _ model: BranchRowModel,
        merge: (title: String, action: () -> Void)? = nil,
        onSelect: @escaping () -> Void = {}
    ) {
        self.model = model
        self.merge = merge
        self.onSelect = onSelect
    }

    public var body: some View {
        HStack(spacing: HootSpace.s6) {
            Image(systemName: iconName)
                .font(.system(size: 10.5, weight: model.isCurrent ? .semibold : .regular))
                .foregroundStyle(iconColor)
                .frame(width: 14)
                .accessibilityHidden(true)
            Text(model.name)
                .font(HootType.path.font)
                .foregroundStyle(HootColor.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
            if model.isCurrent {
                Text("current")
                    .font(HootType.label.font)
                    .foregroundStyle(HootColor.accentText)
                    .fixedSize()
            } else if model.isRemote {
                Text("remote")
                    .font(HootType.meta.font)
                    .foregroundStyle(HootColor.textSecondary)
                    .padding(.horizontal, HootSpace.s4)
                    .overlay(Capsule().strokeBorder(HootColor.separator, lineWidth: 0.5))
                    .fixedSize()
            }
            Spacer(minLength: HootSpace.s6)
            if !model.age.isEmpty {
                Text(model.age)
                    .font(HootType.meta.font.monospacedDigit())
                    .foregroundStyle(HootColor.textSecondary)
            }
        }
        .padding(.horizontal, HootSpace.s8)
        .frame(height: HootSize.fileRowHeight)
        .background(rowFill, in: RoundedRectangle(cornerRadius: HootRadius.sm, style: .continuous))
        .overlay(alignment: .leading) {
            if model.isCurrent {
                Capsule()
                    .fill(HootColor.accent)
                    .frame(width: 2.5)
                    .padding(.vertical, HootSpace.s4)
            }
        }
        .hootFocusRing((isFocused && !focusedByPointer) || forced == .focus, cornerRadius: HootRadius.sm, inset: 0)
        .contentShape(Rectangle())
        .onTapGesture {
            focusedByPointer = true
            isFocused = true
            if let merge, NSEvent.modifierFlags.contains(.option) {
                merge.action()
            } else {
                onSelect()
            }
        }
        .onChange(of: isFocused) { _, focused in
            if !focused {
                focusedByPointer = false
            }
        }
        .trackingHover($isHovered)
        .help(merge.map { "\(model.tooltip)\n⌥-click: \($0.title)" } ?? model.tooltip)
        .contextMenu {
            if let merge {
                Button(merge.title, systemImage: "arrow.triangle.merge", action: merge.action)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.accessibilityLabel)
        .accessibilityAddTraits(model.isCurrent ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, onSelect)
        .modifier(MergeAccessibilityAction(merge: merge))
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(.return, phases: .down) { press in
            if let merge, press.modifiers.contains(.option) {
                merge.action()
            } else {
                onSelect()
            }
            return .handled
        }
        .onKeyPress(.space) { onSelect(); return .handled }
    }

    /// VoiceOver's actions menu offers the merge too.
    private struct MergeAccessibilityAction: ViewModifier {
        let merge: (title: String, action: () -> Void)?

        func body(content: Content) -> some View {
            if let merge {
                content.accessibilityAction(named: Text(merge.title), merge.action)
            } else {
                content
            }
        }
    }

    private var iconName: String {
        if model.isCurrent {
            return "checkmark"
        }
        return model.isRemote ? "cloud" : "arrow.branch"
    }

    private var iconColor: Color {
        if model.isCurrent {
            return HootColor.accentText
        }
        return model.isRemote ? HootColor.info : HootColor.textSecondary
    }

    private var rowFill: Color {
        if model.isCurrent {
            return HootColor.accentFill
        }
        return isHovered || forced == .hover ? HootColor.fillHover : .clear
    }
}
