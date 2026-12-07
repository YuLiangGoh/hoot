import SwiftUI

// MARK: - Glass surfaces

/// The popover's glass look, inside the panel: controls are frosted panes with a bright top edge, and
/// the expanded repository is a raised pane. The panel itself is the system's glass (macOS 26) or
/// popover material (macOS 15); what's on it is drawn here, so it looks the same on both and keeps
/// its contrast over any wallpaper. With Reduce Transparency, the panes are solid.
public enum HootGlass {
    /// The panel's corner radius: Liquid Glass windows are rounder.
    public static var panelRadius: CGFloat {
        if #available(macOS 26, *) {
            24
        } else {
            HootRadius.lg
        }
    }

    /// The tint over the panel's glass, light enough for the desktop to show through but enough to keep
    /// text readable over a busy wallpaper: every text colour stays at 4.5:1 or more over a dark
    /// window (Light) or a bright one (Dark). Before macOS 26 the panel is the design's popover material.
    public static var panelTint: Color {
        if #available(macOS 26, *) {
            panelTintToken.color
        } else {
            HootColor.material
        }
    }

    /// `panelTint` on macOS 26. `ContrastTests` checks the text colours over it.
    static let panelTintToken = glassToken("glass-panel", light: RGBA(250, 250, 252, 0.82), dark: RGBA(28, 28, 34, 0.82))

    /// What goes over the panel's glass for a chosen transparency, from 0 (solid) to 1 (clearest).
    /// 0.5 is `panelTint` as designed. Clearer fades the tint out, down to the bare glass; more solid
    /// lays the opaque `background` under the tint until nothing shows through.
    public static func panelGround(transparency: Double) -> PanelGround {
        let value = transparency.isFinite ? min(max(transparency, 0), 1) : 0.5
        return value >= 0.5
            ? PanelGround(tintOpacity: (1 - value) / 0.5, solidOpacity: 0)
            : PanelGround(tintOpacity: 1, solidOpacity: (0.5 - value) / 0.5)
    }

    /// A frosted control: search, the filter track, header buttons.
    static let paneFill = glassColor("glass-pane", light: RGBA(255, 255, 255, 0.5), dark: RGBA(255, 255, 255, 0.09))
    /// A raised pane: the expanded repository, the selected filter. Kept dark in Dark, so the text and
    /// status colours on it keep their contrast.
    static let raisedFill = raisedToken.color
    static let raisedToken = glassToken("glass-raised", light: RGBA(255, 255, 255, 0.72), dark: RGBA(255, 255, 255, 0.07))
    /// The light caught by a pane's top edge.
    static let highlight = glassColor("glass-highlight", light: RGBA(255, 255, 255, 0.95), dark: RGBA(255, 255, 255, 0.16))
    /// The hairline that separates a pane from a pale backdrop.
    static let rim = glassColor("glass-rim", light: RGBA(0, 0, 0, 0.06), dark: RGBA(255, 255, 255, 0.08))
}

/// The layers over the panel's glass: the opaque background, then the tint.
public struct PanelGround: Equatable, Sendable {
    public var tintOpacity: Double
    public var solidOpacity: Double
}

private struct PanelGroundView: View {
    let transparency: Double
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if reduceTransparency {
            HootColor.background
        } else {
            let ground = HootGlass.panelGround(transparency: transparency)
            ZStack {
                HootColor.background.opacity(ground.solidOpacity)
                HootGlass.panelTint.opacity(ground.tintOpacity)
            }
        }
    }
}

public extension View {
    /// The panel's ground: the tint over the glass at the chosen transparency, or the opaque
    /// background under Reduce Transparency.
    func hootPanelGround(transparency: Double = 0.5) -> some View {
        background(PanelGroundView(transparency: transparency))
    }
}

private func glassColor(_ name: String, light: RGBA, dark: RGBA) -> Color {
    glassToken(name, light: light, dark: dark).color
}

/// Increase Contrast keeps the pane but draws its rim at full strength.
private func glassToken(_ name: String, light: RGBA, dark: RGBA) -> HootColorToken {
    let rim = name == "glass-rim"
    return HootColorToken(
        name: name, light: light, dark: dark,
        highContrastLight: rim ? RGBA(0, 0, 0, 0.3) : light,
        highContrastDark: rim ? RGBA(255, 255, 255, 0.35) : dark
    )
}

public enum HootGlassLevel: Sendable {
    /// Frosted, flush with the panel.
    case pane
    /// Raised above the panel, with a soft shadow.
    case raised
}

private struct GlassBackground: ViewModifier {
    let level: HootGlassLevel
    let cornerRadius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if reduceTransparency {
            content
                .background(level == .raised ? HootColor.surface : HootColor.surfaceSecondary, in: shape)
                .overlay(shape.strokeBorder(HootColor.controlBorder, lineWidth: 0.5).allowsHitTesting(false))
        } else {
            content
                .background(level == .raised ? HootGlass.raisedFill : HootGlass.paneFill, in: shape)
                .overlay {
                    // Bright along the top edge, fading down the sides: light caught by the glass.
                    shape
                        .strokeBorder(
                            LinearGradient(
                                colors: [HootGlass.highlight, HootGlass.highlight.opacity(0)],
                                startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.35)
                            ),
                            lineWidth: 1
                        )
                        .allowsHitTesting(false)
                }
                .overlay(shape.strokeBorder(HootGlass.rim, lineWidth: 0.5).allowsHitTesting(false))
                .shadow(
                    color: .black.opacity(level == .raised ? (colorScheme == .dark ? 0.25 : 0.08) : 0),
                    radius: 9, y: 6
                )
        }
    }
}

public extension View {
    /// A glass pane behind this view: frosted with a bright top edge, or solid under Reduce Transparency.
    func hootGlass(_ level: HootGlassLevel = .pane, cornerRadius: CGFloat) -> some View {
        modifier(GlassBackground(level: level, cornerRadius: cornerRadius))
    }
}

// MARK: - Tones

/// A status colour: its text colour and its tinted fill.
public enum HootTone: Sendable, CaseIterable {
    case neutral, info, warning, success, danger, accent

    public var color: Color {
        switch self {
        case .neutral: HootColor.textSecondary
        case .info: HootColor.info
        case .warning: HootColor.warning
        case .success: HootColor.success
        case .danger: HootColor.danger
        case .accent: HootColor.accentText
        }
    }

    public var fill: Color {
        switch self {
        case .neutral: HootColor.neutralFill
        case .info: HootColor.infoFill
        case .warning: HootColor.warningFill
        case .success: HootColor.successFill
        case .danger: HootColor.dangerFill
        case .accent: HootColor.accentFill
        }
    }
}

// MARK: - Tile and pill

/// A repository's tile: its initial (or a symbol) on its status colour.
public struct StatusTile: View {
    let text: String?
    let systemImage: String?
    let tone: HootTone

    public init(initialOf name: String, tone: HootTone) {
        text = name.first.map { String($0).uppercased() } ?? "?"
        systemImage = nil
        self.tone = tone
    }

    public init(systemImage: String, tone: HootTone) {
        text = nil
        self.systemImage = systemImage
        self.tone = tone
    }

    public var body: some View {
        Group {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 14, weight: .semibold))
            } else if let text {
                Text(text)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
            }
        }
        .foregroundStyle(tone.color)
        .frame(width: 32, height: 32)
        .background(tone.fill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// A short status in a tinted pill: "↑2", "4 files", "✓ Synced".
public struct StatusPill: View {
    let text: String
    let systemImage: String?
    let tone: HootTone

    public init(_ text: String, systemImage: String? = nil, tone: HootTone) {
        self.text = text
        self.systemImage = systemImage
        self.tone = tone
    }

    public var body: some View {
        HStack(spacing: 2) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 9, weight: .bold))
            }
            Text(text)
                .monospacedDigit()
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(tone.color)
        .padding(.horizontal, 7)
        .frame(height: 20)
        .background(tone.fill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .fixedSize()
    }
}
