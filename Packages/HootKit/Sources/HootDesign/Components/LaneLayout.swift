/// Where each commit of a short history sits in the History tab's lane graph, and the lines that
/// join it to its parents (Phase 16). Pure and deterministic: the same commits always give the
/// same layout, much as `git log --graph` lays them out.
///
/// Commits must be in topological order (children before parents), newest first. Each row
/// records the lines running from it down to the next row; a line whose commit isn't in the list
/// (beyond the 20th commit, or outside the window) keeps going and runs off the bottom.
///
/// Lanes keep their position until they end, so a line never shifts sideways while it passes
/// other commits. At most `maxColumns` lanes are shown; any further ones are folded into the
/// last, the "…" lane, drawn dashed.
public struct LaneLayout: Equatable, Sendable {
    /// The input: a commit and its parents, first parent first.
    public struct Commit: Equatable, Sendable {
        public var id: String
        public var parents: [String]

        public init(id: String, parents: [String]) {
            self.id = id
            self.parents = parents
        }
    }

    /// A line from one row down to the next (or off the bottom after the last row).
    public struct Line: Hashable, Sendable {
        /// The lane the line leaves this row in.
        public var from: Int
        /// The lane it reaches the next row in.
        public var into: Int
        /// It starts at this row's node rather than passing beside it.
        public var startsAtNode: Bool
        /// It ends at the next row's node rather than passing beside it.
        public var endsAtNode: Bool
        /// Part of the checked-out branch's first-parent line, drawn in the accent colour.
        public var isMain: Bool
        /// Runs in the "…" lane that stands for every lane beyond the last shown one.
        public var isFolded: Bool

        public init(from: Int, into: Int, startsAtNode: Bool, endsAtNode: Bool, isMain: Bool = false, isFolded: Bool = false) {
            self.from = from
            self.into = into
            self.startsAtNode = startsAtNode
            self.endsAtNode = endsAtNode
            self.isMain = isMain
            self.isFolded = isFolded
        }
    }

    public struct Row: Equatable, Sendable {
        public var id: String
        /// The lane of this row's node.
        public var column: Int
        /// The node is on the checked-out branch's first-parent line.
        public var isMain: Bool
        public var isMerge: Bool
        /// The node sits in the "…" lane.
        public var isFolded: Bool
        /// The lines from this row down to the next one; after the last row, off the bottom.
        public var lines: [Line]
    }

    /// The default number of lanes that fit beside a commit in the 380 pt popover.
    public static let maxColumns = 4

    public private(set) var rows: [Row]
    /// Lanes shown, at most `maxColumns`.
    public private(set) var columns: Int
    /// More lanes were needed than shown; the last one stands for the rest.
    public private(set) var isFolded: Bool
    private var indexByID: [String: Int]

    /// - Parameters:
    ///   - commits: Newest first, children before parents.
    ///   - mainTip: The checked-out commit; its first-parent line is the branch's own. Defaults to
    ///     the first commit.
    public init(_ commits: [Commit], mainTip: String? = nil, maxColumns: Int = LaneLayout.maxColumns) {
        let maxColumns = max(1, maxColumns)
        var builder = Builder(mainTip: mainTip)
        builder.append(contentsOf: commits)
        var unfolded = builder.rows
        let needed = builder.columns
        isFolded = needed > maxColumns
        columns = min(needed, maxColumns)
        if isFolded {
            unfolded = unfolded.map { Self.fold($0, at: maxColumns - 1) }
        }
        rows = unfolded
        indexByID = [:]
        for (index, row) in rows.enumerated() where indexByID[row.id] == nil {
            indexByID[row.id] = index
        }
    }

    public func row(_ id: String) -> Row? {
        indexByID[id].map { rows[$0] }
    }

    // MARK: - Layout

    /// Lays commits out as they arrive, a page at a time, for histories too long to load at once
    /// (the full graph window). Appending pages gives the same rows as laying the whole list out
    /// in one go. Nothing is folded: every lane is kept.
    public struct Builder: Sendable {
        /// Every row so far. The last row's lines run off the bottom until the next commit arrives.
        public var rows: [Row] {
            guard var last = pending else { return complete }
            last.lines = open.map { $0.closed(next: nil, column: 0) }
            return complete + [last]
        }

        /// Lanes needed so far.
        public private(set) var columns = 0

        private var complete: [Row] = []
        private var pending: Row?
        private var lanes: [Lane?] = []
        private var open: [OpenLine] = []
        /// The next commit on the checked-out branch's first-parent line; `nil` once it leaves the list.
        private var nextMain: String?
        private var waitsForTip: Bool

        /// - Parameter mainTip: The checked-out commit; defaults to the first commit appended.
        public init(mainTip: String? = nil) {
            nextMain = mainTip
            waitsForTip = mainTip == nil
        }

        public mutating func append(contentsOf commits: some Sequence<Commit>) {
            for commit in commits {
                append(commit)
            }
        }

        /// Commits must come newest first, children before parents.
        public mutating func append(_ commit: Commit) {
            if waitsForTip {
                nextMain = commit.id
                waitsForTip = false
            }
            let expecting = lanes.indices.filter { lanes[$0]?.hash == commit.id }
            let column = expecting.first ?? LaneLayout.firstFree(in: lanes, from: 0)
            if var last = pending {
                last.lines = open.map { $0.closed(next: commit.id, column: column) }
                complete.append(last)
            }
            for lane in expecting {
                lanes[lane] = nil
            }
            if column == lanes.count {
                lanes.append(nil)
            }

            // Lanes that only pass beside this node keep going straight down.
            open = lanes.indices.compactMap { index in
                lanes[index].map { OpenLine(from: index, lane: index, startsAtNode: false, isMain: $0.isMain, hash: $0.hash) }
            }

            let isMain = nextMain == commit.id
            var parents: [String] = []
            for parent in commit.parents where !parents.contains(parent) {
                parents.append(parent)
            }
            if isMain {
                nextMain = parents.first
            }
            for (position, parent) in parents.enumerated() {
                let edgeIsMain = isMain && position == 0
                let lane = LaneLayout.place(parent, position: position, below: column, isMain: edgeIsMain, in: &lanes)
                open.append(OpenLine(from: column, lane: lane, startsAtNode: true, isMain: edgeIsMain, hash: parent))
            }
            while lanes.last.map({ $0 == nil }) == true {
                lanes.removeLast()
            }
            columns = open.reduce(max(columns, column + 1)) { max($0, $1.from + 1, $1.lane + 1) }
            pending = Row(id: commit.id, column: column, isMain: isMain, isMerge: parents.count > 1, isFolded: false, lines: [])
        }
    }

    private struct Lane: Sendable {
        var hash: String
        var isMain: Bool
    }

    /// A line whose end isn't known until the next row's node is placed.
    private struct OpenLine: Sendable {
        var from: Int
        var lane: Int
        var startsAtNode: Bool
        var isMain: Bool
        var hash: String

        func closed(next id: String?, column: Int) -> Line {
            let ends = hash == id
            return Line(from: from, into: ends ? column : lane, startsAtNode: startsAtNode, endsAtNode: ends, isMain: isMain)
        }
    }

    /// The lane the line from a node at `column` to its parent at `position` runs in.
    private static func place(_ parent: String, position: Int, below column: Int, isMain: Bool, in lanes: inout [Lane?]) -> Int {
        if position > 0, let existing = lanes.firstIndex(where: { $0?.hash == parent }) {
            // Another child already leads to this parent: join its lane.
            return existing
        }
        // The first parent always continues straight below the node (its lane was just freed), so
        // the branch's line never shifts sideways; if another lane leads to the same parent too,
        // the two meet at the parent's row. Other parents branch off to the right.
        let lane = position == 0 ? column : firstFree(in: lanes, from: column + 1)
        if lane == lanes.count {
            lanes.append(nil)
        }
        lanes[lane] = Lane(hash: parent, isMain: isMain)
        return lane
    }

    private static func firstFree(in lanes: [Lane?], from start: Int) -> Int {
        guard start < lanes.count else { return lanes.count }
        return lanes[start...].firstIndex { $0 == nil } ?? lanes.count
    }

    /// Moves every lane from `last` on into lane `last`, dropping lines that become duplicates.
    private static func fold(_ row: Row, at last: Int) -> Row {
        var folded = row
        folded.column = min(row.column, last)
        folded.isFolded = row.column >= last
        var seen = Set<Line>()
        folded.lines = row.lines.compactMap { line in
            let moved = Line(
                from: min(line.from, last),
                into: min(line.into, last),
                startsAtNode: line.startsAtNode,
                endsAtNode: line.endsAtNode,
                isMain: line.isMain,
                isFolded: line.from >= last || line.into >= last
            )
            return seen.insert(moved).inserted ? moved : nil
        }
        return folded
    }
}
