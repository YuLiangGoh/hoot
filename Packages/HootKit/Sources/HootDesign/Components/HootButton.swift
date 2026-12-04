import SwiftUI

/// Button hierarchy from the design: one `primary` per surface; `secondary`, `plain` and `danger`
/// are quieter; `icon` is for header and file-row glyph buttons.
public struct HootButtonStyle: ButtonStyle {
    public enum Kind: Sendable {
        case primary, secondary, plain, danger, icon
    }

    public enum Size: Sendable {
        /// 28 px (32 px for primary).
        case regular
        /// 22 px, inside rows and feedback.
        case small
        /// 32 px, a secondary beside a primary.
        case large
    }

    let kind: Kind
    let size: Size
    let isLoading: Bool

    public init(_ kind: Kind, size: Size = .regular, isLoading: Bool = false) {
        self.kind = kind
        self.size = size
        self.isLoading = isLoading
    }

    public func makeBody(configuration: Configuration) -> some View {
        HootButtonBody(configuration: configuration, kind: kind, size: size, isLoading: isLoading)
    }
}

private struct HootButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: HootButtonStyle.Kind
    let size: HootButtonStyle.Size
    let isLoading: Bool

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.hootControlFocused) private var isFocused
    @Environment(\.hootForcedInteraction) private var forced
    @State private var isHovered = false

    private var hovered: Bool {
        isEnabled && !isLoading && (isHovered || forced == .hover)
    }

    private var pressed: Bool {
        isEnabled && !isLoading && (configuration.isPressed || forced == .pressed)
    }

    private var height: CGFloat {
        switch (kind, size) {
        case (_, .small): 22
        case (.primary, _), (_, .large): HootSize.primaryHeight
        default: HootSize.controlHeight
        }
    }

    private var horizontalPadding: CGFloat {
        switch (kind, size) {
        case (.icon, _): 0
        case (_, .small): HootSpace.s8
        case (.primary, _): HootSpace.s14
        case (_, .large): HootSpace.s12
        default: HootSpace.s10
        }
    }

    private var foreground: Color {
        // A busy icon button (Refresh while refreshing) looks disabled, as in the design.
        guard isEnabled, !(isLoading && kind == .icon) else { return HootColor.disabled }
        switch kind {
        case .primary: return HootColor.onAccent
        case .secondary, .plain: return HootColor.textPrimary
        case .danger: return HootColor.danger
        case .icon: return hovered ? HootColor.textPrimary : HootColor.textSecondary
        }
    }

    private var fill: Color {
        if !isEnabled {
            return kind == .icon ? .clear : HootColor.disabledFill
        }
        switch kind {
        case .primary:
            if isLoading || pressed {
                return HootColor.accentPressed
            }
            return hovered ? HootColor.accentHover : HootColor.accent
        case .secondary:
            return HootColor.surface
        case .danger:
            return hovered ? HootColor.dangerFill : HootColor.surface
        case .plain, .icon:
            if pressed {
                return HootColor.fillPressed
            }
            return hovered ? HootColor.fillHover : .clear
        }
    }

    /// Secondary buttons wash over their surface rather than replacing it.
    private var wash: Color {
        guard kind == .secondary, isEnabled else { return .clear }
        if pressed {
            return HootColor.fillPressed
        }
        return hovered ? HootColor.fillHover : .clear
    }

    private var hasOutline: Bool {
        isEnabled && (kind == .secondary || kind == .danger)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: HootRadius.sm, style: .continuous)
        HStack(spacing: HootSpace.s6) {
            if isLoading, kind != .icon {
                HootSpinner()
            }
            configuration.label
        }
        .font(size == .small ? .system(size: 11, weight: .medium) : HootType.button.font)
        .lineLimit(1)
        .foregroundStyle(foreground)
        .padding(.horizontal, horizontalPadding)
        .frame(minWidth: kind == .icon ? height : nil, minHeight: height, maxHeight: height)
        .background(fill, in: shape)
        .overlay(shape.fill(wash))
        .overlay(shape.strokeBorder(hasOutline ? HootColor.controlBorder : .clear, lineWidth: 0.5))
        .modifier(OutlineShadow(isOn: hasOutline))
        .contentShape(shape)
        .hootFocusRing(isFocused || forced == .focus, cornerRadius: HootRadius.sm)
        .trackingHover($isHovered)
        .allowsHitTesting(!isLoading)
        .accessibilityAddTraits(isLoading ? .updatesFrequently : [])
    }

    private struct OutlineShadow: ViewModifier {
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

/// A button with the design's label rules: a title (and optional SF Symbol), or a symbol only.
public struct HootButton: View {
    private let title: String?
    private let systemImage: String?
    private let accessibilityText: String
    private let kind: HootButtonStyle.Kind
    private let size: HootButtonStyle.Size
    private let loadingTitle: String?
    private let isSpinning: Bool
    private let action: () -> Void
    @FocusState private var isFocused: Bool

    /// - Parameter loadingTitle: When set, the button is busy: a spinner and this label
    ///   ("Pushing…") replace the title, and clicks are ignored.
    public init(
        _ title: String,
        systemImage: String? = nil,
        kind: HootButtonStyle.Kind = .secondary,
        size: HootButtonStyle.Size = .regular,
        loadingTitle: String? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        accessibilityText = loadingTitle ?? title
        self.kind = kind
        self.size = size
        self.loadingTitle = loadingTitle
        isSpinning = false
        self.action = action
    }

    /// An icon-only button. `label` is the tooltip and the VoiceOver name.
    /// - Parameter isSpinning: The symbol rotates and the button is disabled (Refresh while refreshing, R12).
    public init(systemImage: String, label: String, isSpinning: Bool = false, action: @escaping () -> Void) {
        title = nil
        self.systemImage = systemImage
        accessibilityText = label
        kind = .icon
        size = .regular
        loadingTitle = nil
        self.isSpinning = isSpinning
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            if let loadingTitle {
                Text(loadingTitle)
            } else {
                HStack(spacing: HootSpace.s6) {
                    if let systemImage {
                        Image(systemName: systemImage)
                            .font(.system(size: title == nil ? 14 : 11, weight: title == nil ? .regular : .semibold))
                            .symbolEffect(.rotate, options: .repeating, isActive: isSpinning)
                    }
                    if let title {
                        Text(title)
                    }
                }
            }
        }
        // Busy (a loading title, or a spinning icon) ignores clicks.
        .buttonStyle(HootButtonStyle(kind, size: size, isLoading: loadingTitle != nil || isSpinning))
        .focused($isFocused)
        .environment(\.hootControlFocused, isFocused)
        .focusEffectDisabled()
        .help(title == nil ? accessibilityText : "")
        .accessibilityLabel(accessibilityText)
    }
}
