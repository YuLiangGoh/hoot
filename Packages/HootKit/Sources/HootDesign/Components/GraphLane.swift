import SwiftUI

/// The lane graph beside History's commits (Phase 16).
///
/// Each commit row puts a `GraphLaneNode` where its dot goes; the list draws every line once,
/// with `.graphLanes(_:)`, between the nodes' actual positions. So the lines run on through rows
/// that aren't commits (the upstream marker, the incoming header) and rows of any height.
///
/// Restrained on purpose: lines in `text-tertiary`, the checked-out branch's own first-parent
/// line in accent, and lanes beyond the fourth folded into one dashed lane. The graph is
/// decorative to VoiceOver; rows say "merge commit" instead.
public enum GraphLane {
    /// Distance between lane centres.
    public static let laneSpacing: CGFloat = 10
    public static let nodeSize: CGFloat = 8
    static let lineWidth: CGFloat = 1.5
    /// Space left between a line and the node it starts or ends at.
    static let nodeGap: CGFloat = 1.5
    /// The height over which a line moves from one lane to another.
    static let bendHeight: CGFloat = 14

    /// The width a node slot takes for `columns` lanes.
    public static func width(columns: Int) -> CGFloat {
        nodeSize + CGFloat(max(columns, 1) - 1) * laneSpacing
    }

    /// Where a row's node sits.
    public struct Placement: Equatable, Sendable {
        public var column: Int
        public var columns: Int

        public init(column: Int, columns: Int) {
            self.column = column
            self.columns = columns
        }
    }
}

public extension LaneLayout {
    func placement(_ id: String) -> GraphLane.Placement? {
        row(id).map { GraphLane.Placement(column: $0.column, columns: columns) }
    }

    /// How far rows that aren't commits (a marker, a header) indent their content so the lines
    /// pass beside it: the graph's width and the space before a commit's subject.
    var gutter: CGFloat {
        GraphLane.width(columns: columns) + HootSpace.s8
    }
}

/// A commit's dot: hollow for commits on the remote, filled accent for unpushed ones, a hollow
/// `info` ring for incoming ones. Each row also says so in text, so colour isn't the only cue.
public struct CommitDot: View {
    public enum Style: Sendable {
        case pushed
        case unpushed
        case incoming
    }

    let style: Style

    public init(_ style: Style) {
        self.style = style
    }

    public var body: some View {
        Circle()
            .fill(style == .unpushed ? HootColor.accent : Color.clear)
            .strokeBorder(stroke, lineWidth: 1.5)
            .frame(width: GraphLane.nodeSize, height: GraphLane.nodeSize)
            .accessibilityHidden(true)
    }

    private var stroke: Color {
        switch style {
        case .pushed: HootColor.textTertiary
        case .unpushed: HootColor.accent
        case .incoming: HootColor.info
        }
    }
}

/// A row's node: the dot in its lane, in a slot as wide as the graph, so every row's text starts
/// at the same place. Reports where it is to `.graphLanes(_:)`.
public struct GraphLaneNode: View {
    let id: String
    let placement: GraphLane.Placement
    let style: CommitDot.Style

    public init(id: String, placement: GraphLane.Placement, style: CommitDot.Style) {
        self.id = id
        self.placement = placement
        self.style = style
    }

    public var body: some View {
        CommitDot(style)
            .padding(.leading, CGFloat(placement.column) * GraphLane.laneSpacing)
            .frame(width: GraphLane.width(columns: placement.columns), alignment: .leading)
            .anchorPreference(key: GraphLaneNodeKey.self, value: .bounds) { [id: $0] }
            .accessibilityHidden(true)
    }
}

struct GraphLaneNodeKey: PreferenceKey {
    static let defaultValue: [String: Anchor<CGRect>] = [:]

    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { first, _ in first }
    }
}

public extension View {
    /// Draws `layout`'s lines between the `GraphLaneNode`s inside this view.
    func graphLanes(_ layout: LaneLayout?) -> some View {
        overlayPreferenceValue(GraphLaneNodeKey.self) { anchors in
            if let layout, !layout.rows.isEmpty {
                GeometryReader { proxy in
                    GraphLaneLines(layout: layout, nodes: anchors.mapValues { proxy[$0] })
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}

/// The lines, drawn once for the whole list.
struct GraphLaneLines: View {
    let layout: LaneLayout
    /// Each node slot's frame, in this view's coordinates.
    let nodes: [String: CGRect]

    var body: some View {
        Canvas { context, size in
            for path in GraphLanePaths.make(layout: layout, nodes: nodes, bottom: size.height) {
                var style = StrokeStyle(lineWidth: GraphLane.lineWidth, lineCap: .round)
                if path.isFolded {
                    style.dash = [2, 3]
                }
                context.stroke(path.path, with: .color(path.isMain ? HootColor.accent : HootColor.textTertiary), style: style)
            }
        }
    }
}

/// The geometry, apart from drawing so it can be tested.
enum GraphLanePaths {
    struct Stroke {
        var path: Path
        var isMain: Bool
        var isFolded: Bool
    }

    static func x(_ column: Int, in slot: CGRect) -> CGFloat {
        slot.minX + GraphLane.nodeSize / 2 + CGFloat(column) * GraphLane.laneSpacing
    }

    /// Main lines last, so they're drawn on top where lines cross.
    static func make(layout: LaneLayout, nodes: [String: CGRect], bottom: CGFloat) -> [Stroke] {
        let trim = GraphLane.nodeSize / 2 + GraphLane.nodeGap
        var strokes: [Stroke] = []
        for (index, row) in layout.rows.enumerated() {
            guard let slot = nodes[row.id] else { continue }
            let next = layout.rows.indices.contains(index + 1) ? nodes[layout.rows[index + 1].id] : nil
            if index + 1 < layout.rows.count, next == nil {
                continue // The next row isn't on screen yet.
            }
            for line in row.lines {
                let start = CGPoint(x: x(line.from, in: slot), y: slot.midY + (line.startsAtNode ? trim : 0))
                let end = if let next {
                    CGPoint(x: x(line.into, in: next), y: next.midY - (line.endsAtNode ? trim : 0))
                } else {
                    CGPoint(x: x(line.into, in: slot), y: bottom)
                }
                guard end.y > start.y else { continue }
                // A line converging into a node bends just before it; one branching off a merge
                // (or moving over to a lane) bends just after leaving.
                let bendsAtEnd = line.endsAtNode && !(line.startsAtNode && line.into > line.from)
                strokes.append(Stroke(
                    path: path(from: start, to: end, bendsAtEnd: bendsAtEnd),
                    isMain: line.isMain,
                    isFolded: line.isFolded
                ))
            }
        }
        return strokes.filter { !$0.isMain } + strokes.filter(\.isMain)
    }

    static func path(from start: CGPoint, to end: CGPoint, bendsAtEnd: Bool) -> Path {
        Path { path in
            path.move(to: start)
            guard abs(start.x - end.x) > 0.5 else {
                path.addLine(to: end)
                return
            }
            let bend = min(GraphLane.bendHeight, end.y - start.y)
            if bendsAtEnd {
                let top = end.y - bend
                path.addLine(to: CGPoint(x: start.x, y: top))
                path.addCurve(
                    to: end,
                    control1: CGPoint(x: start.x, y: top + bend / 2),
                    control2: CGPoint(x: end.x, y: top + bend / 2)
                )
            } else {
                let bottom = start.y + bend
                path.addCurve(
                    to: CGPoint(x: end.x, y: bottom),
                    control1: CGPoint(x: start.x, y: start.y + bend / 2),
                    control2: CGPoint(x: end.x, y: start.y + bend / 2)
                )
                path.addLine(to: end)
            }
        }
    }
}
