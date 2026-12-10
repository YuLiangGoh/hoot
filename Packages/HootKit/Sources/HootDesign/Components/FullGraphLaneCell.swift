import SwiftUI

/// Per-row lane graph cell for the full graph window (Phase 19).
///
/// Unlike the popover's `.graphLanes(_:)` overlay (which caps at 4 lanes and draws one `Canvas`
/// over ~20 rows), the full graph window holds tens of thousands of fixed-height rows in a lazy
/// list and never folds lanes. Each row draws its own seamless top-half (incoming from the row
/// above) and bottom-half (outgoing to the row below) plus its commit node.
public struct FullGraphLaneCell: View {
    public static let laneSpacing: CGFloat = 14
    public static let nodeSize: CGFloat = 8
    public static let rowHeight: CGFloat = 28
    public static let maxInlineLanes = 12

    private static let lineWidth: CGFloat = 1.75
    private static let mainLineWidth: CGFloat = 2.25
    private static let nodeGap: CGFloat = 1.5

    let row: LaneLayout.Row
    let incomingLines: [LaneLayout.Line]
    let columns: Int
    let isHead: Bool
    let isSelected: Bool

    public init(
        row: LaneLayout.Row,
        incomingLines: [LaneLayout.Line],
        columns: Int,
        isHead: Bool = false,
        isSelected: Bool = false
    ) {
        self.row = row
        self.incomingLines = incomingLines
        self.columns = max(columns, 1)
        self.isHead = isHead
        self.isSelected = isSelected
    }

    public static func width(columns: Int) -> CGFloat {
        let count = max(columns, 1)
        return nodeSize + CGFloat(count - 1) * laneSpacing + HootSpace.s8
    }

    public static func color(forLane column: Int, isMain: Bool) -> Color {
        if isMain {
            return HootColor.graphLane1
        }
        let palette: [Color] = [
            HootColor.graphLane1,
            HootColor.graphLane2,
            HootColor.graphLane3,
            HootColor.graphLane4,
            HootColor.graphLane5,
            HootColor.graphLane6,
        ]
        return palette[abs(column) % palette.count]
    }

    public var body: some View {
        let spacing = Self.laneSpacing
        let nodeSize = Self.nodeSize
        let lineWidth = Self.lineWidth
        let mainLineWidth = Self.mainLineWidth
        let nodeGap = Self.nodeGap
        Canvas { context, size in
            let midY = size.height / 2
            let nodeRadius = nodeSize / 2
            let nodeStop = nodeRadius + nodeGap

            func x(_ column: Int) -> CGFloat {
                HootSpace.s4 + nodeRadius + CGFloat(column) * spacing
            }

            // 1. Top half: incoming segments from row i-1's bottom (y = 0) into row i's midY.
            // Draw non-main first, main on top.
            let sortedIncoming = incomingLines.sorted { !$0.isMain && $1.isMain }
            for line in sortedIncoming {
                let startX = x(line.from)
                let endX = x(line.into)
                let endY = line.endsAtNode ? midY - nodeStop : midY
                var path = Path()
                path.move(to: CGPoint(x: startX, y: 0))
                if line.from == line.into {
                    path.addLine(to: CGPoint(x: endX, y: endY))
                } else {
                    let ctrlY = endY * 0.55
                    path.addCurve(
                        to: CGPoint(x: endX, y: endY),
                        control1: CGPoint(x: startX, y: ctrlY),
                        control2: CGPoint(x: endX, y: endY - ctrlY * 0.5)
                    )
                }
                let laneColor = Self.color(forLane: line.from == line.into ? line.into : line.from, isMain: line.isMain)
                context.stroke(
                    path,
                    with: .color(laneColor),
                    style: StrokeStyle(
                        lineWidth: line.isMain ? mainLineWidth : lineWidth,
                        lineCap: .round
                    )
                )
            }

            // 2. Bottom half: outgoing segments from row i's midY to row i's bottom (y = size.height).
            // Straight vertical at x(line.from) so it meets row i+1's top at x(line.from) with zero seam.
            let sortedOutgoing = row.lines.sorted { !$0.isMain && $1.isMain }
            for line in sortedOutgoing {
                let startX = x(line.from)
                let startY = line.startsAtNode ? midY + nodeStop : midY
                var path = Path()
                path.move(to: CGPoint(x: startX, y: startY))
                path.addLine(to: CGPoint(x: startX, y: size.height))
                let laneColor = Self.color(forLane: line.from, isMain: line.isMain)
                context.stroke(
                    path,
                    with: .color(laneColor),
                    style: StrokeStyle(
                        lineWidth: line.isMain ? mainLineWidth : lineWidth,
                        lineCap: .round
                    )
                )
            }

            // 3. Commit node at (x(row.column), midY).
            let centerX = x(row.column)
            let rect = CGRect(
                x: centerX - nodeRadius,
                y: midY - nodeRadius,
                width: nodeSize,
                height: nodeSize
            )
            let nodeColor = Self.color(forLane: row.column, isMain: row.isMain)
            let circle = Path(ellipseIn: rect)
            if isHead {
                // HEAD commit gets a filled node with a subtle outer ring.
                context.fill(circle, with: .color(nodeColor))
                let ringRect = rect.insetBy(dx: -2, dy: -2)
                context.stroke(Path(ellipseIn: ringRect), with: .color(nodeColor.opacity(0.45)), lineWidth: 1.5)
            } else if row.isMerge {
                // Merge commit: hollow ring with slightly heavier stroke.
                context.stroke(circle, with: .color(nodeColor), lineWidth: 2)
            } else {
                context.fill(circle, with: .color(nodeColor))
            }
        }
        .frame(width: Self.width(columns: columns), height: Self.rowHeight)
        .accessibilityHidden(true)
    }
}

/// A compact pill showing a branch, remote branch, or tag on a commit row in the full graph window.
public struct GraphRefBadge: View {
    public enum Style: Sendable, Equatable {
        case head
        case localBranch
        case remoteBranch
        case tag
    }

    let name: String
    let style: Style

    public init(name: String, style: Style) {
        self.name = name
        self.style = style
    }

    public var body: some View {
        HStack(spacing: HootSpace.s2) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .semibold))
            }
            Text(name)
                .hootText(HootType.label)
                .lineLimit(1)
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, HootSpace.s6)
        .padding(.vertical, 1)
        .background(background, in: RoundedRectangle(cornerRadius: HootRadius.xs, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: HootRadius.xs, style: .continuous)
                .strokeBorder(border, lineWidth: 0.5)
        )
        .fixedSize()
    }

    private var symbol: String? {
        switch style {
        case .head: "arrow.triangle.branch"
        case .localBranch: nil
        case .remoteBranch: "cloud"
        case .tag: "tag"
        }
    }

    private var foreground: Color {
        switch style {
        case .head: HootColor.onAccent
        case .localBranch: HootColor.accentText
        case .remoteBranch: HootColor.info
        case .tag: HootColor.warning
        }
    }

    private var background: Color {
        switch style {
        case .head: HootColor.accent
        case .localBranch: HootColor.accentFill
        case .remoteBranch: HootColor.infoFill
        case .tag: HootColor.warningFill
        }
    }

    private var border: Color {
        switch style {
        case .head: Color.clear
        case .localBranch: HootColor.accentText.opacity(0.25)
        case .remoteBranch: HootColor.info.opacity(0.25)
        case .tag: HootColor.warning.opacity(0.25)
        }
    }
}
