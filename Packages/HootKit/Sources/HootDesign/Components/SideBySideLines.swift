import AppKit
import SwiftUI

/// A diff's rows as two columns, the old file on the left and the new one on the right (Phase 21):
/// each side keeps its own line numbers and − or + marker, a blank faces the longer side's extra lines,
/// and the characters that changed within a paired line are tinted and underlined (never colour alone).
/// Each column is half the width; a long line wraps within its column and its row grows to fit, so the
/// two sides stay level and nothing scrolls sideways.
public struct SideBySideLines: View {
    let rows: [SideBySideRow]
    let numberWidth: CGFloat
    let minWidth: CGFloat
    let selection: DiffSelection?
    let selectedSide: SideBySideRows.Side?
    let onSelect: ((Int, SideBySideRows.Side, Bool) -> Void)?
    let onCopy: ((Int, SideBySideRows.Side) -> Void)?
    /// Over the columns instead of "Before" and "After": a conflict's "Ours · main" and "Theirs · feature".
    let columnTitles: (left: String, right: String)?

    static let dividerWidth: CGFloat = 1

    public init(
        _ rows: [SideBySideRow],
        minWidth: CGFloat = 0,
        selection: DiffSelection? = nil,
        selectedSide: SideBySideRows.Side? = nil,
        onSelect: ((Int, SideBySideRows.Side, Bool) -> Void)? = nil,
        onCopy: ((Int, SideBySideRows.Side) -> Void)? = nil,
        columnTitles: (left: String, right: String)? = nil
    ) {
        self.columnTitles = columnTitles
        self.rows = rows
        self.minWidth = minWidth
        self.selection = selection
        self.selectedSide = selectedSide
        self.onSelect = onSelect
        self.onCopy = onCopy
        let cells = rows.flatMap { [$0.left, $0.right].compactMap(\.self) }
        let digits = String(cells.lazy.map { max($0.oldNumber ?? 0, $0.newNumber ?? 0) }.max() ?? 0).count
        numberWidth = CGFloat(max(digits, 2)) * DiffLines.characterWidth + HootSpace.s8
    }

    /// Below this the columns are too narrow to read: `DiffView` stays inline and says so.
    public static let minimumWidth: CGFloat = 640

    var gutterWidth: CGFloat {
        numberWidth + DiffLines.markerWidth
    }

    /// Each column: half the view, and never less than a gutter and 20 characters of code.
    var columnWidth: CGFloat {
        max((minWidth - Self.dividerWidth) / 2, gutterWidth + 20 * DiffLines.characterWidth)
    }

    private var hasOld: Bool {
        rows.contains { $0.left != nil }
    }

    private var hasNew: Bool {
        rows.contains { $0.right != nil }
    }

    public var body: some View {
        LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
            Section {
                ForEach(rows) { row in
                    switch row.content {
                    case let .hunk(hunk): self.hunk(hunk)
                    case let .pair(left, right): pair(row, left, right)
                    }
                }
            } header: {
                header
            }
        }
        .frame(width: columnWidth * 2 + Self.dividerWidth, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Changed lines, side by side")
    }

    /// "Before" and "After" over the columns, saying when a side is empty because the file is new or deleted.
    private var header: some View {
        HStack(spacing: 0) {
            if let columnTitles {
                columnTitle(columnTitles.left)
                divider
                columnTitle(columnTitles.right)
            } else {
                columnTitle(hasOld ? "Before" : "Before · New file")
                divider
                columnTitle(hasNew ? "After" : "After · Deleted")
            }
        }
        .frame(height: DiffLines.rowHeight + HootSpace.s6)
        .background(HootColor.surfaceSecondary)
        .overlay(alignment: .bottom) {
            Rectangle().fill(HootColor.separator).frame(height: 0.5)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func columnTitle(_ text: String) -> some View {
        Text(text)
            .font(HootType.meta.font)
            .foregroundStyle(HootColor.textSecondary)
            .padding(.leading, gutterWidth)
            .frame(width: columnWidth, alignment: .leading)
    }

    private var divider: some View {
        Rectangle()
            .fill(HootColor.separator)
            .frame(width: Self.dividerWidth)
    }

    private func pair(_ row: SideBySideRow, _ left: DiffRow?, _ right: DiffRow?) -> some View {
        HStack(alignment: .top, spacing: 0) {
            cell(left, side: .left, change: row.leftChange)
            divider
            cell(right, side: .right, change: row.rightChange)
        }
        // As tall as the taller side's wrapped line, both cells filling it.
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spokenLabel(left, right))
        .accessibilityAddTraits(
            isSelected(left, .left) || isSelected(right, .right) ? [.isStaticText, .isSelected] :
                .isStaticText
        )
    }

    /// Both sides of a row: "Removed, line 12: a; Added, line 12: b". A context line is read once.
    public nonisolated static func spokenLabel(_ left: DiffRow?, _ right: DiffRow?) -> String {
        if let left, let right, left.id == right.id {
            return left.accessibilityLabel
        }
        return [left, right].compactMap { $0?.accessibilityLabel }.joined(separator: "; ")
    }

    private func isSelected(_ row: DiffRow?, _ side: SideBySideRows.Side) -> Bool {
        guard let row, selectedSide == side else { return false }
        return selection?.contains(row.id) == true
    }

    @ViewBuilder
    private func cell(_ row: DiffRow?, side: SideBySideRows.Side, change: Range<Int>?) -> some View {
        if let row, row.kind == .noNewline {
            Text("No newline at end of file")
                .font(HootType.meta.font)
                .italic()
                .foregroundStyle(HootColor.diffGutterText)
                .padding(.leading, gutterWidth)
                .frame(width: columnWidth, alignment: .leading)
                .frame(minHeight: DiffLines.rowHeight, maxHeight: .infinity, alignment: .topLeading)
        } else if let row {
            line(row, side: side, change: change)
        } else {
            // A blank facing the other side's extra lines: no number, no marker.
            HootColor.surfaceSecondary
                .frame(width: columnWidth)
                .frame(minHeight: DiffLines.rowHeight, maxHeight: .infinity)
        }
    }

    private func line(_ row: DiffRow, side: SideBySideRows.Side, change: Range<Int>?) -> some View {
        let isSelected = isSelected(row, side)
        return HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text((side == .left ? row.oldNumber : row.newNumber).map(String.init) ?? "")
                .foregroundStyle(HootColor.diffGutterText)
                .frame(width: numberWidth, alignment: .trailing)
            Text(marker(row.kind))
                .foregroundStyle(row.kind == .added ? HootColor.success : HootColor.danger)
                .frame(width: DiffLines.markerWidth)
            // Wraps within its column; the row grows to the taller side.
            Text(Self.code(row, change: change) + (row.showsCR ? Self.carriageReturn : AttributedString()))
                .foregroundStyle(HootColor.textPrimary)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, HootSpace.s8)
        }
        .font(HootType.code.font)
        .padding(.vertical, (DiffLines.rowHeight - Self.lineHeight) / 2)
        .frame(width: columnWidth, alignment: .leading)
        .frame(minHeight: DiffLines.rowHeight, maxHeight: .infinity, alignment: .topLeading)
        .background(alignment: .leading) {
            if isSelected {
                HootColor.accentFill.overlay(alignment: .leading) {
                    HootColor.accent.frame(width: 2)
                }
            }
        }
        .background(fill(row.kind))
        .contentShape(Rectangle())
        .onTapGesture {
            onSelect?(row.id, side, NSEvent.modifierFlags.contains(.shift))
        }
        .contextMenu {
            if let onCopy {
                Button("Copy") { onCopy(row.id, side) }
            }
        }
    }

    /// SF Mono's own line height at the code size: a single line is centred in its row, as inline.
    static let lineHeight: CGFloat = {
        let font = NSFont.monospacedSystemFont(ofSize: HootType.code.size, weight: .regular)
        return min(ceil(font.ascender - font.descender + font.leading), DiffLines.rowHeight)
    }()

    /// " ␍" after a line whose ending differs, in the gutter's colour.
    static var carriageReturn: AttributedString {
        var mark = AttributedString(" ␍")
        mark.foregroundColor = HootColor.diffGutterText
        return mark
    }

    /// The line's text, with the changed characters tinted and underlined.
    static func code(_ row: DiffRow, change: Range<Int>?) -> AttributedString {
        let text = DiffLines.displayText(row.text)
        var code = AttributedString(text)
        guard let change, change.upperBound <= text.count else { return code }
        let start = code.index(code.startIndex, offsetByCharacters: change.lowerBound)
        let end = code.index(code.startIndex, offsetByCharacters: change.upperBound)
        code[start ..< end].backgroundColor = row.kind == .added ? HootColor.diffAddedEmphasis : HootColor.diffRemovedEmphasis
        code[start ..< end].underlineStyle = .single
        return code
    }

    private func hunk(_ row: DiffRow) -> some View {
        HStack(spacing: HootSpace.s8) {
            Text(row.text)
            if !row.detail.isEmpty {
                Text(row.detail)
            }
        }
        .font(HootType.code.font)
        .foregroundStyle(HootColor.diffGutterText)
        .lineLimit(1)
        .truncationMode(.tail)
        .padding(.leading, gutterWidth)
        .padding(.trailing, HootSpace.s8)
        .frame(width: columnWidth * 2 + Self.dividerWidth, height: DiffLines.hunkHeight, alignment: .leading)
        .background(HootColor.diffHunkFill)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilityLabel)
        .accessibilityAddTraits(.isStaticText)
    }

    private func marker(_ kind: DiffRow.Kind) -> String {
        switch kind {
        case .added: "+"
        case .removed: "−"
        default: ""
        }
    }

    private func fill(_ kind: DiffRow.Kind) -> Color {
        switch kind {
        case .added: HootColor.diffAddedFill
        case .removed: HootColor.diffRemovedFill
        default: .clear
        }
    }
}
