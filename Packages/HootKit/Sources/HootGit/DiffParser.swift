import Foundation

/// Parses `git diff` output (unified, with git's extended headers) into `FileDiff`s.
///
/// Paths are read from the headers on a best-effort basis; `GitRepository.diff(for:)` knows the real
/// paths from status and sets them. Text that isn't valid UTF-8 is decoded lossily.
public enum DiffParser {
    /// - Parameter lineLimit: A file with more lines than this, across its hunks, becomes `.tooLarge`.
    public static func parse(_ data: Data, lineLimit: Int = .max) -> [FileDiff] {
        var parser = State(lineLimit: lineLimit)
        var lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
        if lines.last?.isEmpty == true {
            lines.removeLast() // the newline that ends the output
        }
        for line in lines {
            parser.read(line)
        }
        return parser.finish()
    }

    private struct State {
        let lineLimit: Int
        var files: [FileDiff] = []
        var current: FileDiff?
        var hunks: [DiffHunk] = []
        var lineCount = 0
        var isBinary = false
        /// Lines still to come in the open hunk, old and new side.
        var oldLeft = 0
        var newLeft = 0
        var oldNumber = 0
        var newNumber = 0

        init(lineLimit: Int) {
            self.lineLimit = lineLimit
        }

        var inHunk: Bool {
            oldLeft > 0 || newLeft > 0
        }

        var tooLarge: Bool {
            lineCount > lineLimit
        }

        mutating func read(_ bytes: Data.SubSequence) {
            if inHunk, let marker = bytes.first, [UInt8(ascii: " "), UInt8(ascii: "+"), UInt8(ascii: "-")].contains(marker) {
                readHunkLine(marker: marker, body: bytes.dropFirst())
                return
            }
            if inHunk, bytes.isEmpty {
                // An empty context line whose leading space was stripped (by an editor or a mail client).
                readHunkLine(marker: UInt8(ascii: " "), body: bytes)
                return
            }
            let line = String(decoding: bytes, as: UTF8.self)
            if line.hasPrefix("\\") {
                markNoNewline()
            } else if line.hasPrefix("diff --git ") || line.hasPrefix("diff --cc ") {
                startFile(header: line)
            } else if line.hasPrefix("@@ ") {
                startHunk(line)
            } else if current != nil {
                readHeader(line)
            }
        }

        // MARK: Headers

        mutating func startFile(header: String) {
            endFile()
            current = FileDiff(path: Self.pathFromDiffLine(header) ?? "", content: .text([]))
        }

        mutating func readHeader(_ line: String) {
            if line.hasPrefix("Binary files ") || line == "GIT binary patch" {
                isBinary = true
            } else if !readMode(line) {
                readPath(line)
            }
        }

        static var modeHeaders: [(prefix: String, side: WritableKeyPath<FileDiff, String?>)] {
            [
                ("new file mode ", \.newMode),
                ("deleted file mode ", \.oldMode),
                ("old mode ", \.oldMode),
                ("new mode ", \.newMode),
            ]
        }

        /// "new file mode 100644", "old mode …", and "index abc..def 100644", which gives the mode when
        /// it's the same on both sides.
        mutating func readMode(_ line: String) -> Bool {
            for header in Self.modeHeaders where line.hasPrefix(header.prefix) {
                current?[keyPath: header.side] = String(line.dropFirst(header.prefix.count))
                return true
            }
            guard line.hasPrefix("index ") else { return false }
            let parts = line.split(separator: " ")
            if parts.count == 3, current?.oldMode == nil, current?.newMode == nil {
                current?.oldMode = String(parts[2])
                current?.newMode = String(parts[2])
            }
            return true
        }

        /// "rename from/to", then "--- a/…" and "+++ b/…".
        mutating func readPath(_ line: String) {
            if line.hasPrefix("rename from ") {
                current?.oldPath = Self.unquote(String(line.dropFirst(12)))
            } else if line.hasPrefix("rename to ") {
                current?.path = Self.unquote(String(line.dropFirst(10)))
            } else if line.hasPrefix("--- "), line != "--- /dev/null", current?.oldPath == nil,
                      let path = Self.stripPrefix(String(line.dropFirst(4)), "a/"), path != current?.path
            {
                current?.oldPath = path
            } else if line.hasPrefix("+++ "), line != "+++ /dev/null",
                      let path = Self.stripPrefix(String(line.dropFirst(4)), "b/")
            {
                current?.path = path
            }
        }

        // MARK: Hunks

        mutating func startHunk(_ line: String) {
            guard current != nil, let hunk = Self.parseHunkHeader(line) else { return }
            hunks.append(hunk)
            oldLeft = hunk.oldCount
            newLeft = hunk.newCount
            oldNumber = hunk.oldStart
            newNumber = hunk.newStart
        }

        mutating func readHunkLine(marker: UInt8, body: Data.SubSequence) {
            var body = body
            let endsWithCR = body.last == UInt8(ascii: "\r")
            if endsWithCR {
                body = body.dropLast()
            }
            var line = DiffLine(kind: .context, text: "", endsWithCR: endsWithCR)
            switch marker {
            case UInt8(ascii: "+"):
                line.kind = .added
                line.newNumber = newNumber
                newNumber += 1
                newLeft -= 1
            case UInt8(ascii: "-"):
                line.kind = .removed
                line.oldNumber = oldNumber
                oldNumber += 1
                oldLeft -= 1
            default:
                line.oldNumber = oldNumber
                line.newNumber = newNumber
                oldNumber += 1
                newNumber += 1
                oldLeft -= 1
                newLeft -= 1
            }
            lineCount += 1
            guard !tooLarge, !hunks.isEmpty else { return }
            line.text = String(decoding: body, as: UTF8.self)
            hunks[hunks.count - 1].lines.append(line)
        }

        mutating func markNoNewline() {
            guard !hunks.isEmpty, !hunks[hunks.count - 1].lines.isEmpty else { return }
            hunks[hunks.count - 1].lines[hunks[hunks.count - 1].lines.count - 1].noNewlineAtEnd = true
        }

        // MARK: Finishing

        mutating func endFile() {
            guard var file = current else { return }
            if tooLarge {
                file.content = .tooLarge
            } else if isBinary {
                file.content = .binary(oldSize: nil, newSize: nil)
            } else if let submodule = Self.submodule(file, hunks) {
                file.content = submodule
            } else {
                file.content = .text(hunks)
            }
            files.append(file)
            current = nil
            hunks = []
            lineCount = 0
            isBinary = false
            oldLeft = 0
            newLeft = 0
        }

        mutating func finish() -> [FileDiff] {
            endFile()
            return files
        }

        // MARK: Helpers

        /// "@@ -12,7 +12,9 @@ func load()". A count left out means 1.
        static func parseHunkHeader(_ line: String) -> DiffHunk? {
            let parts = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: false)
            guard parts.count >= 4, parts[3] == "@@",
                  let old = range(parts[1], sign: "-"), let new = range(parts[2], sign: "+")
            else { return nil }
            let context = parts.count == 5 ? String(parts[4]) : ""
            return DiffHunk(
                oldStart: old.start,
                oldCount: old.count,
                newStart: new.start,
                newCount: new.count,
                context: context,
                lines: []
            )
        }

        static func range(_ field: Substring, sign: Character) -> (start: Int, count: Int)? {
            guard field.first == sign else { return nil }
            let numbers = field.dropFirst().split(separator: ",", omittingEmptySubsequences: false)
            guard let start = numbers.first.flatMap({ Int($0) }) else { return nil }
            let count = numbers.count > 1 ? Int(numbers[1]) : 1
            return count.map { (start, $0) }
        }

        /// A submodule's diff is one "Subproject commit <hash>[-dirty]" line per side.
        static func submodule(_ file: FileDiff, _ hunks: [DiffHunk]) -> DiffContent? {
            let lines = hunks.flatMap(\.lines)
            let prefix = "Subproject commit "
            guard file.oldMode == "160000" || file.newMode == "160000",
                  !lines.isEmpty, lines.allSatisfy({ $0.text.hasPrefix(prefix) })
            else { return nil }
            func commit(_ kind: DiffLine.Kind) -> (hash: String, dirty: Bool)? {
                guard let text = lines.last(where: { $0.kind == kind })?.text.dropFirst(prefix.count) else { return nil }
                let dirty = text.hasSuffix("-dirty")
                return (String(dirty ? text.dropLast(6) : text), dirty)
            }
            let old = commit(.removed) ?? commit(.context)
            let new = commit(.added) ?? commit(.context)
            return .submodule(oldCommit: old?.hash, newCommit: new?.hash, isDirty: new?.dirty ?? false)
        }

        /// "diff --git a/x b/x": the path, when both sides are the same (no rename).
        static func pathFromDiffLine(_ line: String) -> String? {
            let rest = line.split(separator: " ", maxSplits: 2).dropFirst(2).first.map(String.init) ?? ""
            if rest.hasPrefix("\"") {
                // Quoted: "a/x y" "b/x y"
                let halves = rest.components(separatedBy: "\" \"")
                guard halves.count == 2 else { return nil }
                return stripPrefix("\"" + halves[1], "b/")
            }
            guard rest.count >= 5, (rest.count - 1).isMultiple(of: 2) else { return nil }
            let half = (rest.count - 1) / 2
            let old = rest.prefix(half)
            let new = rest.suffix(half)
            guard old.hasPrefix("a/"), new.hasPrefix("b/"), old.dropFirst(2) == new.dropFirst(2) else { return nil }
            return String(new.dropFirst(2))
        }

        /// Strips "a/" or "b/" from a header path, unquoting it first if git quoted it.
        static func stripPrefix(_ raw: String, _ prefix: String) -> String? {
            var path = unquote(raw)
            if path.hasSuffix("\t") {
                path.removeLast()
            }
            return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
        }

        /// Git quotes paths with unusual characters C-style: "a/caf\303\251.txt".
        static func unquote(_ raw: String) -> String {
            guard raw.count >= 2, raw.hasPrefix("\""), raw.hasSuffix("\"") else { return raw }
            var bytes: [UInt8] = []
            var chars = Array(raw.utf8.dropFirst().dropLast())[...]
            while let byte = chars.popFirst() {
                guard byte == UInt8(ascii: "\\"), let next = chars.popFirst() else {
                    bytes.append(byte)
                    continue
                }
                switch next {
                case UInt8(ascii: "n"): bytes.append(10)
                case UInt8(ascii: "t"): bytes.append(9)
                case UInt8(ascii: "0") ... UInt8(ascii: "7"):
                    var value = Int(next - UInt8(ascii: "0"))
                    for _ in 0 ..< 2 {
                        guard let digit = chars.first, (UInt8(ascii: "0") ... UInt8(ascii: "7")).contains(digit) else { break }
                        value = value * 8 + Int(digit - UInt8(ascii: "0"))
                        chars.removeFirst()
                    }
                    bytes.append(UInt8(truncatingIfNeeded: value))
                default: bytes.append(next)
                }
            }
            return String(decoding: bytes, as: UTF8.self)
        }
    }
}
