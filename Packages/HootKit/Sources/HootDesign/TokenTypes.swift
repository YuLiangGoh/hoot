import AppKit
import SwiftUI

/// Semantic colours. The values are generated from `doc/Hoot/tokens.json` (see `Generated/Tokens.swift`).
/// Every colour follows Light/Dark and Increase Contrast automatically.
public enum HootColor {}

/// An sRGB colour: 0–255 channels, 0–1 alpha.
public struct RGBA: Sendable, Equatable {
    public var red, green, blue, alpha: Double

    public init(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public var nsColor: NSColor {
        NSColor(srgbRed: red / 255, green: green / 255, blue: blue / 255, alpha: alpha)
    }

    /// WCAG relative luminance (ignores alpha).
    public var luminance: Double {
        func channel(_ value: Double) -> Double {
            let srgb = value / 255
            return srgb <= 0.039_28 ? srgb / 12.92 : pow((srgb + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(red) + 0.7152 * channel(green) + 0.0722 * channel(blue)
    }

    /// This colour drawn over an opaque `background`.
    public func composited(over background: RGBA) -> RGBA {
        RGBA(
            red * alpha + background.red * (1 - alpha),
            green * alpha + background.green * (1 - alpha),
            blue * alpha + background.blue * (1 - alpha)
        )
    }

    /// WCAG contrast ratio against another opaque colour.
    public func contrast(with other: RGBA) -> Double {
        let (lighter, darker) = (max(luminance, other.luminance), min(luminance, other.luminance))
        return (lighter + 0.05) / (darker + 0.05)
    }
}

public enum HootAppearance: Sendable, CaseIterable {
    case light, dark, highContrastLight, highContrastDark

    init(_ appearance: NSAppearance) {
        switch appearance.bestMatch(from: [
            .aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua,
        ]) {
        case .darkAqua?: self = .dark
        case .accessibilityHighContrastAqua?: self = .highContrastLight
        case .accessibilityHighContrastDarkAqua?: self = .highContrastDark
        default: self = .light
        }
    }
}

public struct HootColorToken: Sendable {
    public let name: String
    public let light: RGBA
    public let dark: RGBA
    public let highContrastLight: RGBA
    public let highContrastDark: RGBA

    public func value(for appearance: HootAppearance) -> RGBA {
        switch appearance {
        case .light: light
        case .dark: dark
        case .highContrastLight: highContrastLight
        case .highContrastDark: highContrastDark
        }
    }

    /// A dynamic `NSColor` that resolves against the drawing appearance.
    public var nsColor: NSColor {
        NSColor(name: NSColor.Name("hoot.\(name)")) { appearance in
            value(for: HootAppearance(appearance)).nsColor
        }
    }

    public var color: Color {
        Color(nsColor: nsColor)
    }
}

/// A text style from the design: size, line height and weight.
public struct HootTextStyle: Sendable {
    public let size: CGFloat
    public let lineHeight: CGFloat
    public let weight: Font.Weight
    public let design: Font.Design

    public init(size: CGFloat, lineHeight: CGFloat, weight: Int, design: Font.Design) {
        self.size = size
        self.lineHeight = lineHeight
        self.design = design
        self.weight = switch weight {
        case ..<450: .regular
        case ..<550: .medium
        case ..<650: .semibold
        default: .bold
        }
    }

    public var font: Font {
        .system(size: size, weight: weight, design: design)
    }

    public var nsFont: NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight.nsWeight)
        guard design == .monospaced else { return base }
        return NSFont.monospacedSystemFont(ofSize: size, weight: weight.nsWeight)
    }

    /// Extra spacing between lines so wrapped text matches the design's line height.
    public var lineSpacing: CGFloat {
        max(0, lineHeight - (nsFont.ascender - nsFont.descender + nsFont.leading))
    }
}

extension Font.Weight {
    var nsWeight: NSFont.Weight {
        switch self {
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        default: .regular
        }
    }
}

public extension View {
    /// Applies a design text style: font, line spacing for wrapped text, and tabular digits for mono.
    func hootText(_ style: HootTextStyle) -> some View {
        font(style.font)
            .lineSpacing(style.lineSpacing)
            .monospacedDigit()
    }
}

public struct HootShadowLayer: Sendable {
    public let x, y, blur: CGFloat
    public let color: RGBA

    public init(x: CGFloat, y: CGFloat, blur: CGFloat, color: RGBA) {
        self.x = x
        self.y = y
        self.blur = blur
        self.color = color
    }
}

public struct HootShadowToken: Sendable {
    public let light: [HootShadowLayer]
    public let dark: [HootShadowLayer]

    public init(light: [HootShadowLayer], dark: [HootShadowLayer]) {
        self.light = light
        self.dark = dark
    }
}

private struct HootShadowModifier: ViewModifier {
    let token: HootShadowToken
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let layers = colorScheme == .dark ? token.dark : token.light
        // CSS blur is twice SwiftUI's shadow radius.
        layers.reduce(AnyView(content)) { view, layer in
            AnyView(view.shadow(color: Color(nsColor: layer.color.nsColor), radius: layer.blur / 2, x: layer.x, y: layer.y))
        }
    }
}

public extension View {
    func hootShadow(_ token: HootShadowToken) -> some View {
        modifier(HootShadowModifier(token: token))
    }
}

/// Motion from the design README: short, ease-out, no springs. Instant under Reduce Motion.
public enum HootMotion {
    public static let hover = 0.12
    public static let popoverOpen = 0.12
    public static let expand = 0.16

    public static func animation(_ duration: Double, reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeOut(duration: duration)
    }
}
