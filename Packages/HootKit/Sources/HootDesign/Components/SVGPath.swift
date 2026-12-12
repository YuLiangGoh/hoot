import SwiftUI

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
