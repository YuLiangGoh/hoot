import Foundation

/// How a diff is drawn: one column with − and + lines in turn, or the old file beside the new one (Phase 21).
public enum DiffLayout: String, Sendable, CaseIterable {
    case inline
    case sideBySide

    /// The other one: what the toggle switches to.
    public var toggled: DiffLayout {
        self == .inline ? .sideBySide : .inline
    }
}

/// One row of a side-by-side diff: a hunk header across both columns, or a line on each side. A
/// side's cell is the original `DiffRow` (same id), so selection and Copy work per column as they do
/// inline; `nil` is a blank facing the longer side's extra lines.
public struct SideBySideRow: Sendable, Equatable, Identifiable {
    public enum Content: Sendable, Equatable {
        case hunk(DiffRow)
        case pair(left: DiffRow?, right: DiffRow?)
    }

    public var id: Int
    public var content: Content
    /// The characters that changed within a removed line paired with an added one, as offsets into
    /// the displayed text (tabs expanded). `nil` when nothing narrower than the whole line is worth marking.
    public var leftChange: Range<Int>?
    public var rightChange: Range<Int>?

    public init(id: Int, content: Content, leftChange: Range<Int>? = nil, rightChange: Range<Int>? = nil) {
        self.id = id
        self.content = content
        self.leftChange = leftChange
        self.rightChange = rightChange
    }

    public var left: DiffRow? {
        if case let .pair(left, _) = content {
            left
        } else {
            nil
        }
    }

    public var right: DiffRow? {
        if case let .pair(_, right) = content {
            right
        } else {
            nil
        }
    }
}

public enum SideBySideRows {
    public enum Side: Sendable, Equatable {
        case left, right
    }

    /// Lines longer than this aren't compared character by character: the whole line is marked by its fill.
    static let changeCompareLimit = 1000

    /// Pairs a diff's rows: context on both sides; within a hunk, each run of removed lines and the
    /// added lines after it, row by row, the shorter run padded with blanks. "No newline at end of
    /// file" stays with the side its line is on.
    public static func make(_ rows: [DiffRow]) -> [SideBySideRow] {
        var result: [SideBySideRow] = []
        result.reserveCapacity(rows.count)
        var removed: [DiffRow] = []
        var added: [DiffRow] = []
        // What a "no newline" note belongs to: the kind of the line before it.
        var lastKind: DiffRow.Kind?

        func flush() {
            for index in 0 ..< max(removed.count, added.count) {
                let left = index < removed.count ? removed[index] : nil
                let right = index < added.count ? added[index] : nil
                var row = SideBySideRow(id: result.count, content: .pair(left: left, right: right))
                if let left, let right, left.kind == .removed, right.kind == .added {
                    (row.leftChange, row.rightChange) = changedRanges(left.text, right.text)
                }
                result.append(row)
            }
            removed = []
            added = []
        }

        for row in rows {
            switch row.kind {
            case .hunk:
                flush()
                result.append(SideBySideRow(id: result.count, content: .hunk(row)))
            case .context:
                flush()
                result.append(SideBySideRow(id: result.count, content: .pair(left: row, right: row)))
            case .removed:
                // Removed lines after added ones start a new run.
                if !added.isEmpty {
                    flush()
                }
                removed.append(row)
            case .added:
                added.append(row)
            case .noNewline where lastKind == .removed:
                removed.append(row)
            case .noNewline where lastKind == .added:
                added.append(row)
            case .noNewline:
                flush()
                result.append(SideBySideRow(id: result.count, content: .pair(left: row, right: row)))
            }
            if row.kind != .noNewline {
                lastKind = row.kind
            }
        }
        flush()
        return result
    }

    /// The side's lines in order, for selection and Copy: context and removed lines on the left,
    /// context and added lines on the right.
    public static func lines(_ rows: [SideBySideRow], on side: Side) -> [DiffRow] {
        rows.compactMap { side == .left ? $0.left : $0.right }
    }

    /// What differs between two versions of a line once their common start and end are set aside.
    /// `nil` for both when the lines share nothing (the fill already says the whole line changed),
    /// are identical, or are too long to compare.
    public static func changedRanges(_ old: String, _ new: String) -> (Range<Int>?, Range<Int>?) {
        let old = Array(DiffLines.displayText(old))
        let new = Array(DiffLines.displayText(new))
        guard old != new, old.count <= changeCompareLimit, new.count <= changeCompareLimit else { return (nil, nil) }
        var prefix = 0
        while prefix < old.count, prefix < new.count, old[prefix] == new[prefix] {
            prefix += 1
        }
        var suffix = 0
        while suffix < old.count - prefix, suffix < new.count - prefix,
              old[old.count - 1 - suffix] == new[new.count - 1 - suffix]
        {
            suffix += 1
        }
        guard prefix + suffix > 0 else { return (nil, nil) }
        let oldRange = prefix ..< old.count - suffix
        let newRange = prefix ..< new.count - suffix
        return (oldRange.isEmpty ? nil : oldRange, newRange.isEmpty ? nil : newRange)
    }
}
