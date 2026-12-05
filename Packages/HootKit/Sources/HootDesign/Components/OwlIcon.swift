import AppKit
import SwiftUI

/// The menu bar owl's five states (design: MenuBarIcon). Priority across repositories (R8):
/// error › changes (awake) › push › pull › clean (asleep).
public enum OwlState: String, Sendable, CaseIterable {
    case asleep, awake, push, pull, error

    /// VoiceOver label, from the design.
    public var accessibilityLabel: String {
        switch self {
        case .asleep: "Hoot, all repositories clean and synced"
        case .awake: "Hoot, uncommitted changes"
        case .push: "Hoot, commits to push"
        case .pull: "Hoot, commits to pull"
        case .error: "Hoot, a repository needs attention"
        }
    }

    /// Width of the drawing in design units (18 high). Push and pull add an arrow on the right.
    var unitWidth: CGFloat {
        self == .push || self == .pull ? 24 : 18
    }
}

/// The owl drawing ("Commit owl"), in an 18-unit-high coordinate space: the eyes are commits joined by
/// a branch, and the ear tufts are branches ending in commits. In the error state, the right ear's
/// commit turns red.
enum OwlDrawing {
    static let strokeWidth: CGFloat = 1.3

    /// How a part is painted: outlined or filled in the template colour, or the `danger` error dot.
    enum Ink {
        case stroke, fill, errorDot
    }

    struct Part {
        let path: Path
        let style: Ink
    }

    private static let eyes = [CGPoint(x: 5.4, y: 9.6), CGPoint(x: 12.6, y: 9.6)]
    private static let leftEar = CGPoint(x: 2.4, y: 2.6)
    private static let rightEar = CGPoint(x: 15.6, y: 2.6)

    static func parts(for state: OwlState, showsErrorDot: Bool = true) -> [Part] {
        let hasErrorDot = state == .error && showsErrorDot
        var parts = [
            // Tufts, the branch between the eyes, the beak and the chest.
            Part(path: SVGPath.parse("M4.1 7.2C3.3 5.9 2.8 4.7 2.5 3.4M13.9 7.2c.8-1.3 1.3-2.5 1.6-3.8"), style: .stroke),
            Part(path: SVGPath.parse("M8 9.6h2M7.6 12.6L9 14.6l1.4-2M4.4 15.9q4.6 2 9.2 0"), style: .stroke),
            Part(path: circles(radius: 1.05, at: hasErrorDot ? [leftEar] : [leftEar, rightEar]), style: .fill),
            Part(path: circles(radius: 2.6, at: eyes), style: .stroke),
        ]
        switch state {
        case .asleep:
            parts.append(Part(path: SVGPath.parse("M4.1 9.9h2.6M11.3 9.9h2.6"), style: .stroke)) // closed eyes
        case .error:
            parts.append(Part(path: circles(radius: 0.7, at: eyes), style: .fill)) // wide-eyed
        case .awake, .push, .pull:
            parts.append(Part(path: circles(radius: 1.1, at: eyes), style: .fill))
        }
        if hasErrorDot {
            parts.append(Part(path: circles(radius: 2, at: [rightEar]), style: .errorDot))
        }
        if state == .push {
            parts.append(Part(path: SVGPath.parse("M21 14.5V8.6M18.6 10.9L21 8.5l2.4 2.4"), style: .stroke))
        }
        if state == .pull {
            parts.append(Part(path: SVGPath.parse("M21 8.5v5.9M18.6 12.1L21 14.5l2.4-2.4"), style: .stroke))
        }
        return parts
    }

    /// The owl in motion (`OwlActivityView`): the same face, its pupils moved by `pose.look`, its eyes
    /// closed by `pose.lid`, nodding by `pose.nod`; and the push or pull arrow, bobbing.
    static func parts(pose: OwlPose, arrow: OwlState?) -> [Part] {
        let nod = CGAffineTransform(translationX: 0, y: pose.nod)
        var face = [
            Part(path: SVGPath.parse("M4.1 7.2C3.3 5.9 2.8 4.7 2.5 3.4M13.9 7.2c.8-1.3 1.3-2.5 1.6-3.8"), style: .stroke),
            Part(path: SVGPath.parse("M8 9.6h2M7.6 12.6L9 14.6l1.4-2M4.4 15.9q4.6 2 9.2 0"), style: .stroke),
            Part(path: circles(radius: 1.05, at: [leftEar, rightEar]), style: .fill),
            Part(path: circles(radius: 2.6, at: eyes), style: .stroke),
        ]
        if pose.lid > 0.75 {
            face.append(Part(path: SVGPath.parse("M4.1 9.9h2.6M11.3 9.9h2.6"), style: .stroke))
        } else {
            var pupils = Path()
            let height = 2.2 * (1 - pose.lid)
            for eye in eyes {
                pupils.addEllipse(in: CGRect(
                    x: eye.x + pose.look.x - 1.1, y: eye.y + pose.look.y - height / 2, width: 2.2, height: height
                ))
            }
            face.append(Part(path: pupils, style: .fill))
        }
        var parts = face.map { Part(path: $0.path.applying(nod), style: $0.style) }
        if let arrow, arrow == .push || arrow == .pull {
            let path = arrow == .push ? "M21 14.5V8.6M18.6 10.9L21 8.5l2.4 2.4" : "M21 8.5v5.9M18.6 12.1L21 14.5l2.4-2.4"
            let bob = CGAffineTransform(translationX: 0, y: pose.arrowOffset)
            parts.append(Part(path: SVGPath.parse(path).applying(bob), style: .stroke))
        }
        return parts
    }

    private static func circles(radius: CGFloat, at centers: [CGPoint]) -> Path {
        var path = Path()
        for center in centers {
            path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }
        return path
    }
}

/// The owl as a SwiftUI view, drawn in the current foreground colour (template style).
/// Only the error dot has its own colour (`danger`).
public struct OwlIcon: View {
    public let state: OwlState
    public let height: CGFloat

    public init(_ state: OwlState, height: CGFloat = 18) {
        self.state = state
        self.height = height
    }

    public var body: some View {
        Canvas { context, size in
            let scale = size.height / 18
            context.scaleBy(x: scale, y: scale)
            let style = StrokeStyle(lineWidth: OwlDrawing.strokeWidth, lineCap: .round, lineJoin: .round)
            for part in OwlDrawing.parts(for: state) {
                switch part.style {
                case .stroke: context.stroke(part.path, with: .foreground, style: style)
                case .fill: context.fill(part.path, with: .foreground)
                case .errorDot: context.fill(part.path, with: .color(HootColor.danger))
                }
            }
        }
        .frame(width: height * state.unitWidth / 18, height: height)
        .accessibilityElement()
        .accessibilityLabel(state.accessibilityLabel)
        .accessibilityAddTraits(.isImage)
    }
}

@MainActor
public extension OwlIcon {
    /// An `NSImage` for the status item. A template image (macOS tints it for the menu bar and the
    /// pressed highlight), except for the error state: its red dot needs colour, so that image draws
    /// the owl in `labelColor`, which follows the menu bar's appearance.
    static func menuBarImage(_ state: OwlState, height: CGFloat = 18) -> NSImage {
        let ink = state == .error ? NSColor.labelColor : NSColor.black
        let image = drawn(OwlDrawing.parts(for: state), unitWidth: state.unitWidth, height: height, ink: ink)
        image.isTemplate = state != .error
        image.accessibilityDescription = state.accessibilityLabel
        return image
    }

    /// One frame of the menu bar owl acting out `activity` at `time` (a template image). Under Reduce
    /// Motion, pass `animated: false` for the still pose.
    static func menuBarImage(
        _ activity: OwlActivity, at time: TimeInterval, animated: Bool = true, height: CGFloat = 18
    ) -> NSImage {
        let pose = animated ? OwlPose.at(time, for: activity) : OwlPose.still(for: activity)
        let unitWidth = activity.arrow?.unitWidth ?? 18
        let image = drawn(OwlDrawing.parts(pose: pose, arrow: activity.arrow), unitWidth: unitWidth, height: height, ink: .black)
        image.isTemplate = true
        return image
    }

    private static func drawn(_ parts: [OwlDrawing.Part], unitWidth: CGFloat, height: CGFloat, ink: NSColor) -> NSImage {
        let size = NSSize(width: height * unitWidth / 18, height: height)
        return NSImage(size: size, flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let scale = height / 18
            context.scaleBy(x: scale, y: scale)
            context.setLineWidth(OwlDrawing.strokeWidth)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            for part in parts {
                context.addPath(part.path.cgPath)
                switch part.style {
                case .stroke:
                    context.setStrokeColor(ink.cgColor)
                    context.strokePath()
                case .fill:
                    context.setFillColor(ink.cgColor)
                    context.fillPath()
                case .errorDot:
                    context.setFillColor(HootPalette.danger.nsColor.cgColor)
                    context.fillPath()
                }
            }
            return true
        }
    }
}

/// A minimal SVG path-data parser (M L H V C S Q Z, absolute and relative), enough for the owl.
enum SVGPath {
    static func parse(_ data: String) -> Path {
        var builder = Builder(tokens: Tokenizer(data))
        builder.run()
        return builder.path
    }

    private struct Builder {
        var tokens: Tokenizer
        var path = Path()
        var current = CGPoint.zero
        var start = CGPoint.zero
        /// The last cubic control point, reflected by a following `S`.
        var lastControl: CGPoint?
        var command: Character = "M"

        mutating func run() {
            // A command letter, or more numbers repeating the previous command.
            while let next = tokens.peekCommand() ?? (tokens.hasNumber ? command : nil) {
                if tokens.peekCommand() != nil {
                    tokens.skipCommand()
                }
                command = next
                guard apply(command.isLowercase) else { return }
            }
        }

        private mutating func point(relative: Bool) -> CGPoint {
            let base = relative ? current : .zero
            return CGPoint(x: base.x + tokens.number(), y: base.y + tokens.number())
        }

        private mutating func apply(_ relative: Bool) -> Bool {
            switch command.uppercased() {
            case "M": moveTo(relative)
            case "L", "H", "V": lineTo(relative)
            case "C", "S": curveTo(relative)
            case "Q": quadTo(relative)
            case "Z":
                path.closeSubpath()
                current = start
                lastControl = nil
            default: return false
            }
            return true
        }

        private mutating func moveTo(_ relative: Bool) {
            current = point(relative: relative)
            start = current
            path.move(to: current)
            command = relative ? "l" : "L" // further pairs are line-tos
            lastControl = nil
        }

        private mutating func lineTo(_ relative: Bool) {
            switch command.uppercased() {
            case "H": current.x = (relative ? current.x : 0) + tokens.number()
            case "V": current.y = (relative ? current.y : 0) + tokens.number()
            default: current = point(relative: relative)
            }
            path.addLine(to: current)
            lastControl = nil
        }

        private mutating func curveTo(_ relative: Bool) {
            let control1 = command.uppercased() == "S"
                ? lastControl.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
                : point(relative: relative)
            let control2 = point(relative: relative)
            let end = point(relative: relative)
            path.addCurve(to: end, control1: control1, control2: control2)
            lastControl = control2
            current = end
        }

        private mutating func quadTo(_ relative: Bool) {
            let control = point(relative: relative)
            let end = point(relative: relative)
            path.addQuadCurve(to: end, control: control)
            lastControl = nil
            current = end
        }
    }

    struct Tokenizer {
        private let chars: [Character]
        private var index = 0

        init(_ text: String) {
            chars = Array(text)
        }

        private mutating func skipSeparators() {
            while index < chars.count, chars[index] == " " || chars[index] == "," || chars[index] == "\n" {
                index += 1
            }
        }

        mutating func peekCommand() -> Character? {
            skipSeparators()
            guard index < chars.count, chars[index].isLetter else { return nil }
            return chars[index]
        }

        mutating func skipCommand() {
            index += 1
        }

        var hasNumber: Bool {
            mutating get {
                skipSeparators()
                return index < chars.count && (chars[index].isNumber || chars[index] == "-" || chars[index] == ".")
            }
        }

        /// Reads a number, handling SVG's compact forms like "1.6.1" (1.6, .1) and "3-1.8" (3, -1.8).
        mutating func number() -> CGFloat {
            skipSeparators()
            var text = ""
            var seenDot = false
            if index < chars.count, chars[index] == "-" {
                text.append("-")
                index += 1
            }
            while index < chars.count {
                let char = chars[index]
                if char.isNumber {
                    text.append(char)
                } else if char == ".", !seenDot {
                    seenDot = true
                    text.append(char)
                } else {
                    break
                }
                index += 1
            }
            return CGFloat(Double(text) ?? 0)
        }
    }
}
