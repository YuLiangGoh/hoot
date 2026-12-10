import SwiftUI

/// One incoming commit row's display data (Phase 13), plain text so `HootDesign` stays independent of `HootGit`.
public struct IncomingCommitModel: Identifiable, Equatable, Sendable {
    public let hash: String
    public let shortHash: String
    public let subject: String
    public let authorName: String
    public let age: String
    public let tooltip: String
    public let accessibilityLabel: String

    public var id: String {
        hash
    }

    public init(
        hash: String,
        shortHash: String,
        subject: String,
        authorName: String,
        age: String,
        tooltip: String = "",
        accessibilityLabel: String = ""
    ) {
        self.hash = hash
        self.shortHash = shortHash
        self.subject = subject
        self.authorName = authorName
        self.age = age
        self.tooltip = tooltip.isEmpty ? "\(subject)\n\(shortHash) · \(authorName)" : tooltip
        self.accessibilityLabel = accessibilityLabel
            .isEmpty ? "\(subject), by \(authorName), \(age), incoming" : accessibilityLabel
    }
}

/// One commit on `@{upstream}` that hasn't been pulled yet (Phase 13).
///
/// Uses a hollow `info` ring (in its lane when History shows the graph) and an optional `"Incoming"` label so colour is never the
/// only cue.
/// Clicking or pressing Space / Return opens its detail in the side panel.
public struct IncomingCommitRow: View {
    /// Alpha applied to `infoFill` on incoming commit containers so `text-secondary` keeps ≥ 4.5:1 on Dark glass.
    public static let containerTintOpacity: Double = 0.6

    let model: IncomingCommitModel
    let isSelected: Bool
    let showsTag: Bool
    let lane: GraphLane.Placement?
    let onSelect: () -> Void
    let onCopyHash: () -> Void

    @Environment(\.hootForcedInteraction) private var forced
    @FocusState private var isFocused: Bool
    @State private var isHovered = false
    @State private var focusedByPointer = false

    public init(
        _ model: IncomingCommitModel,
        isSelected: Bool = false,
        showsTag: Bool = true,
        lane: GraphLane.Placement? = nil,
        onSelect: @escaping () -> Void = {},
        onCopyHash: @escaping () -> Void = {}
    ) {
        self.model = model
        self.isSelected = isSelected
        self.showsTag = showsTag
        self.lane = lane
        self.onSelect = onSelect
        self.onCopyHash = onCopyHash
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: HootSpace.s8) {
            Group {
                if let lane {
                    GraphLaneNode(id: model.hash, placement: lane, style: .incoming)
                } else {
                    CommitDot(.incoming)
                }
            }
            .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 0.5 }
            VStack(alignment: .leading, spacing: 1) {
                Text(model.subject)
                    .font(HootType.body.font)
                    .foregroundStyle(HootColor.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                HStack(spacing: HootSpace.s4) {
                    Text(model.authorName)
                        .lineLimit(1)
                    Text("·").accessibilityHidden(true)
                    Text(model.shortHash)
                        .font(HootType.mono.font)
                        .layoutPriority(1)
                    if showsTag {
                        Text("Incoming")
                            .font(HootType.label.font)
                            .foregroundStyle(HootColor.info)
                            .layoutPriority(1)
                    }
                }
                .font(HootType.meta.font)
                .foregroundStyle(HootColor.textSecondary)
            }
            Spacer(minLength: HootSpace.s6)
            Text(model.age)
                .font(HootType.meta.font.monospacedDigit())
                .foregroundStyle(HootColor.textSecondary)
        }
        .padding(.horizontal, HootSpace.s6)
        .padding(.vertical, HootSpace.s4)
        .background(background, in: RoundedRectangle(cornerRadius: HootRadius.xs))
        .overlay(alignment: .leading) {
            if isSelected {
                Capsule().fill(HootColor.accent).frame(width: 2.5).padding(.vertical, HootSpace.s4)
            }
        }
        .hootFocusRing((isFocused && !focusedByPointer) || forced == .focus, cornerRadius: HootRadius.xs, inset: 0)
        .contentShape(Rectangle())
        .onTapGesture {
            focusedByPointer = true
            isFocused = true
            onSelect()
        }
        .onChange(of: isFocused) { _, focused in
            if !focused {
                focusedByPointer = false
            }
        }
        .trackingHover($isHovered)
        .help(model.tooltip)
        .contextMenu {
            Button(isSelected ? "Hide Details" : "Show Details", systemImage: "sidebar.right", action: onSelect)
            Button("Copy Commit Hash", systemImage: "doc.on.doc", action: onCopyHash)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.accessibilityLabel)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, onSelect)
        .accessibilityAction(named: isSelected ? "Hide Details" : "Show Details", onSelect)
        .accessibilityAction(named: "Copy Commit Hash", onCopyHash)
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.space, .return]) { _ in
            onSelect()
            return .handled
        }
    }

    private var background: Color {
        if isSelected {
            return HootColor.accentFill
        }
        if isHovered || forced == .hover {
            return HootColor.fillHover
        }
        return .clear
    }
}

/// The Changes tab's `"↓ 3 incoming"` disclosure bar above Pull (Phase 13), folded by default.
/// Shows what Pull will do (`"Pull will merge"` / `"Pull will rebase"`) when the branch is also ahead.
public struct IncomingDisclosureHeader: View {
    let count: Int
    let isExpanded: Bool
    let pullNote: String?
    let pullNoteIsWarning: Bool
    let tooltip: String?
    let onToggle: () -> Void

    @Environment(\.hootForcedInteraction) private var forced
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isFocused: Bool
    @State private var isHovered = false
    @State private var focusedByPointer = false

    public init(
        count: Int,
        isExpanded: Bool,
        pullNote: String? = nil,
        pullNoteIsWarning: Bool = false,
        tooltip: String? = nil,
        onToggle: @escaping () -> Void = {}
    ) {
        self.count = count
        self.isExpanded = isExpanded
        self.pullNote = pullNote
        self.pullNoteIsWarning = pullNoteIsWarning
        self.tooltip = tooltip
        self.onToggle = onToggle
    }

    public var body: some View {
        HStack(spacing: HootSpace.s6) {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(HootColor.textSecondary)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .animation(HootMotion.animation(HootMotion.hover, reduceMotion: reduceMotion), value: isExpanded)
                .frame(width: 10)
                .accessibilityHidden(true)
            HStack(spacing: HootSpace.s4) {
                Image(systemName: "arrow.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(HootColor.info)
                Text("\(count) incoming")
                    .font(HootType.meta.font.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(HootColor.textPrimary)
            }
            Spacer(minLength: HootSpace.s6)
            if let pullNote {
                Text(pullNote)
                    .font(HootType.meta.font)
                    .foregroundStyle(pullNoteIsWarning ? HootColor.warning : HootColor.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .padding(.horizontal, HootSpace.s8)
        .frame(height: 26)
        .background(
            isHovered || forced == .hover ? HootColor.fillHover : .clear,
            in: RoundedRectangle(cornerRadius: HootRadius.sm)
        )
        .hootFocusRing((isFocused && !focusedByPointer) || forced == .focus, cornerRadius: HootRadius.sm, inset: 0)
        .contentShape(Rectangle())
        .onTapGesture {
            focusedByPointer = true
            isFocused = true
            onToggle()
        }
        .onChange(of: isFocused) { _, focused in
            if !focused {
                focusedByPointer = false
            }
        }
        .trackingHover($isHovered)
        .help(tooltip ?? (isExpanded ? "Hide incoming commits" : "Show incoming commits"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(isExpanded ? "expanded" : "collapsed")
        .accessibilityAction(.default, onToggle)
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.space, .return]) { _ in
            onToggle()
            return .handled
        }
    }

    private var accessibilityLabel: String {
        let base = count == 1 ? "1 incoming commit" : "\(count) incoming commits"
        guard let pullNote else { return base }
        return "\(base), \(pullNote)"
    }
}
