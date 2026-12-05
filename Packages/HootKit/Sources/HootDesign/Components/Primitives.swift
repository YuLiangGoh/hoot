import SwiftUI

// MARK: - Interaction state

/// Forces a hover, pressed or focus look, so the gallery and snapshot tests can show every state
/// without a mouse. Real UI never sets it.
public enum HootInteraction: Sendable {
    case hover, pressed, focus
}

public extension EnvironmentValues {
    @Entry var hootForcedInteraction: HootInteraction?
}

extension EnvironmentValues {
    /// Whether this control itself has keyboard focus. SwiftUI's `isFocused` is also true for every
    /// view inside a focused container (a button inside a focused row), so controls track their own.
    @Entry var hootControlFocused = false
}

public extension View {
    func hootForcedInteraction(_ interaction: HootInteraction?) -> some View {
        environment(\.hootForcedInteraction, interaction)
    }
}

/// Hover tracking that respects a forced state.
struct HoverState: ViewModifier {
    @Binding var isHovered: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.onHover { hovering in
            withAnimation(HootMotion.animation(HootMotion.hover, reduceMotion: reduceMotion)) {
                isHovered = hovering
            }
        }
    }
}

public extension View {
    /// Tracks pointer hover, honouring Reduce Motion for the fade.
    func trackingHover(_ isHovered: Binding<Bool>) -> some View {
        modifier(HoverState(isHovered: isHovered))
    }

    /// The design's 2 px solid focus ring, drawn outside (`inset: -3`) or inside (`inset: 2`) the shape.
    func hootFocusRing(_ isVisible: Bool, cornerRadius: CGFloat, inset: CGFloat = -3) -> some View {
        overlay {
            if isVisible {
                RoundedRectangle(cornerRadius: cornerRadius - inset, style: .continuous)
                    .strokeBorder(HootColor.focusRing, lineWidth: 2)
                    .padding(inset)
                    .allowsHitTesting(false)
            }
        }
    }
}

// MARK: - Spinner

/// The design's spinner: a 12 px ring in the current text colour with a quarter gap, one turn
/// every 0.8 s. It's drawn rather than native so it takes the label's colour (white on a primary
/// button). Under Reduce Motion it holds still as a full, dimmer ring.
public struct HootSpinner: View {
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(size: CGFloat = 12) {
        self.size = size
    }

    public var body: some View {
        Group {
            if reduceMotion {
                ring(trim: 1).opacity(0.5)
            } else {
                TimelineView(.animation) { context in
                    let turns = context.date.timeIntervalSinceReferenceDate / 0.8
                    ring(trim: 0.75)
                        .opacity(0.85)
                        .rotationEffect(.degrees(turns.truncatingRemainder(dividingBy: 1) * 360))
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func ring(trim: CGFloat) -> some View {
        Circle()
            .inset(by: 0.75)
            .trim(from: 0, to: trim)
            .stroke(.foreground, style: StrokeStyle(lineWidth: 1.5, lineCap: .butt))
    }
}

// MARK: - Checkbox

/// Include-in-commit checkbox: 14 px, `radius-xs`, `accent` when checked.
/// Use as `Toggle(isOn:) { Text("Include …") }.toggleStyle(.hootCheckbox)`; the label is spoken, not shown.
public struct HootCheckboxStyle: ToggleStyle {
    /// Some but not all of a group is on (a select-all box): drawn with a dash, like `:indeterminate`.
    /// Clicking turns the whole group on.
    var isMixed = false

    public init(isMixed: Bool = false) {
        self.isMixed = isMixed
    }

    public func makeBody(configuration: Configuration) -> some View {
        let isFilled = configuration.isOn || isMixed
        Button { configuration.isOn = isMixed ? true : !configuration.isOn } label: {
            ZStack {
                RoundedRectangle(cornerRadius: HootRadius.xs)
                    .fill(isFilled ? HootColor.accent : HootColor.surface)
                RoundedRectangle(cornerRadius: HootRadius.xs)
                    .strokeBorder(isFilled ? HootColor.accent : HootColor.textTertiary, lineWidth: 1)
                if isMixed {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(HootColor.onAccent)
                        .frame(width: 7, height: 1.75)
                } else if configuration.isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8, weight: .heavy))
                        .foregroundStyle(HootColor.onAccent)
                }
            }
            .frame(width: 14, height: 14)
            .modifier(ConditionalShadow(isOn: isFilled))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .labelsHidden()
        // VoiceOver sees a standard checkbox with the Toggle's label.
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
        .accessibilityValue(isMixed ? "mixed" : "")
    }

    private struct ConditionalShadow: ViewModifier {
        let isOn: Bool
        func body(content: Content) -> some View {
            if isOn {
                content.hootShadow(HootShadow.control)
            } else {
                content
            }
        }
    }
}

public extension ToggleStyle where Self == HootCheckboxStyle {
    static var hootCheckbox: HootCheckboxStyle {
        HootCheckboxStyle()
    }
}

// MARK: - Status markers and dots

/// A file's change kind, as the marker shows it. The design covers M, A, D and ?; renames and
/// conflicts aren't designed yet (see doc/DEVELOPMENT_PLAN.md, Phase 3 notes).
public enum FileStatus: String, Sendable, CaseIterable {
    case modified = "M"
    case added = "A"
    case deleted = "D"
    case untracked = "?"
    case renamed = "R"
    case conflicted = "U"

    public var name: String {
        switch self {
        case .modified: "Modified"
        case .added: "Added"
        case .deleted: "Deleted"
        case .untracked: "Untracked"
        case .renamed: "Renamed"
        case .conflicted: "Conflicted"
        }
    }

    var colors: (text: Color, fill: Color) {
        switch self {
        case .modified: (HootColor.warning, HootColor.warningFill)
        case .added: (HootColor.success, HootColor.successFill)
        case .deleted, .conflicted: (HootColor.danger, HootColor.dangerFill)
        case .untracked: (HootColor.neutral, HootColor.neutralFill)
        case .renamed: (HootColor.info, HootColor.infoFill)
        }
    }
}

/// The M / A / D / ? marker: letter on its tint, 18×16, `radius-xs`. Spoken as the full word.
public struct StatusMarker: View {
    let status: FileStatus

    public init(_ status: FileStatus) {
        self.status = status
    }

    public var body: some View {
        Text(status.rawValue)
            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
            .foregroundStyle(status.colors.text)
            .frame(width: 18, height: 16)
            .background(status.colors.fill, in: RoundedRectangle(cornerRadius: HootRadius.xs))
            .help(status.name)
            .accessibilityLabel(status.name)
    }
}

/// A repository's status dot: changes (`warning`), push/pull only (`info`), or clean (hollow).
public enum RepoDotKind: Sendable {
    case changed, sync, clean
}

public struct StatusDot: View {
    let kind: RepoDotKind

    public init(_ kind: RepoDotKind) {
        self.kind = kind
    }

    public var body: some View {
        Group {
            switch kind {
            case .changed: Circle().fill(HootColor.warning)
            case .sync: Circle().fill(HootColor.info)
            case .clean: Circle().strokeBorder(HootColor.textTertiary, lineWidth: 1.5)
            }
        }
        .frame(width: 8, height: 8)
        .accessibilityHidden(true) // the row's label states the status in words
    }
}
