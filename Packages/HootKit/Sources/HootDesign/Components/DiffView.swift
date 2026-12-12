import AppKit
import SwiftUI

/// One row of a diff as `DiffView` draws it. Built by the feature layer from Git's `FileDiff`.
public struct DiffRow: Sendable, Equatable, Identifiable {
    public enum Kind: Sendable, Equatable {
        case context, added, removed
        /// "@@ -7,7 +7,7 @@" in `text`, the enclosing function in `detail`, its first new line in
        /// `newNumber` and how many there are in `newCount`.
        case hunk
        /// "No newline at end of file", after the line it's about.
        case noNewline
    }

    public var id: Int
    public var kind: Kind
    public var oldNumber: Int?
    public var newNumber: Int?
    public var text: String
    public var detail: String
    public var newCount: Int
    /// Shows a ␍ after the text: the line ends in CRLF where others don't.
    public var showsCR: Bool

    public init(
        id: Int,
        kind: Kind,
        oldNumber: Int? = nil,
        newNumber: Int? = nil,
        text: String = "",
        detail: String = "",
        newCount: Int = 0,
        showsCR: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.oldNumber = oldNumber
        self.newNumber = newNumber
        self.text = text
        self.detail = detail
        self.newCount = newCount
        self.showsCR = showsCR
    }
}

public extension DiffRow {
    /// "Added, line 13: const b = 3". Hunks read their new-side lines: "Lines 7 to 13, in load()".
    var accessibilityLabel: String {
        let text = text.trimmingCharacters(in: .whitespaces).isEmpty ? "blank" : text
        switch kind {
        case .added: return "Added, line \(newNumber ?? 0): \(text)"
        case .removed: return "Removed, line \(oldNumber ?? 0): \(text)"
        case .context: return "Line \(newNumber ?? 0): \(text)"
        case .noNewline: return "No newline at end of file"
        case .hunk:
            let first = newNumber ?? 0
            let count = newCount
            let range = count <= 1 ? "Line \(first)" : "Lines \(first) to \(first + count - 1)"
            return detail.isEmpty ? range : "\(range), in \(detail)"
        }
    }
}

/// A file's diff: old and new line numbers, a + or − marker (colour is never the only cue), the code
/// in SF Mono, and a band for each hunk. Scrolls both ways; long lines don't wrap.
///
/// Whole lines can be selected and copied: click a line, ⇧-click or ⇧↑/⇧↓ to extend, ⌘A for all,
/// ⌘C or the context menu to copy. ⇧Tab gives focus back (`onLeave`).
///
/// Side by side (Phase 21), the same works within the column last clicked (the new file's at first).
/// Narrower than `SideBySideLines.minimumWidth`, it stays inline and says why.
public struct DiffView: View {
    let rows: [DiffRow]
    let layout: DiffLayout
    let pairs: [SideBySideRow]
    let focusRequests: Int
    let onLeave: () -> Void
    let columnTitles: (left: String, right: String)?
    @State private var selection: DiffSelection?
    @State private var side: SideBySideRows.Side = .right
    @State private var width: CGFloat = 0
    @FocusState private var isFocused: Bool

    /// - Parameters:
    ///   - focusRequests: Each change focuses the lines and selects the first one if none is (Tab from
    ///     the file in the popover).
    ///   - onLeave: ⇧Tab: focus goes back to where it came from.
    public init(
        _ rows: [DiffRow],
        layout: DiffLayout = .inline,
        focusRequests: Int = 0,
        columnTitles: (left: String, right: String)? = nil,
        onLeave: @escaping () -> Void = {}
    ) {
        self.rows = rows
        self.columnTitles = columnTitles
        self.layout = layout
        pairs = layout == .sideBySide ? SideBySideRows.make(rows) : []
        self.focusRequests = focusRequests
        self.onLeave = onLeave
    }

    /// Side by side only once there's room for it.
    private var showsSideBySide: Bool {
        layout == .sideBySide && width >= SideBySideLines.minimumWidth
    }

    /// The lines ↑, ↓, ⌘A and Copy work on: all of them inline, the selected column's side by side.
    private var selectableRows: [DiffRow] {
        showsSideBySide ? SideBySideRows.lines(pairs, on: side) : rows
    }

    public var body: some View {
        VStack(spacing: 0) {
            if layout == .sideBySide, width > 0, !showsSideBySide {
                Label("Side by side needs a wider window. Showing the diff inline.", systemImage: "rectangle.split.2x1")
                    .font(HootType.meta.font)
                    .foregroundStyle(HootColor.textSecondary)
                    .padding(.horizontal, HootSpace.s12)
                    .padding(.vertical, HootSpace.s6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("diff-too-narrow")
            }
            GeometryReader { proxy in
                ScrollViewReader { scroller in
                    ScrollView([.vertical, .horizontal]) {
                        if showsSideBySide {
                            SideBySideLines(
                                pairs, minWidth: proxy.size.width, selection: selection, selectedSide: side,
                                onSelect: { id, side, extending in
                                    self.side = side
                                    select(id, extending: extending)
                                },
                                onCopy: { id, side in copy(id, in: SideBySideRows.lines(pairs, on: side)) },
                                columnTitles: columnTitles
                            )
                        } else {
                            DiffLines(rows, minWidth: proxy.size.width, selection: selection, onSelect: select) {
                                copy($0, in: rows)
                            }
                        }
                    }
                    .onChange(of: selection?.head) { _, head in
                        guard let head else { return }
                        // Side by side, rows are pairs: scroll to the pair holding the line.
                        if showsSideBySide {
                            if let pair = pairs.first(where: { $0.left?.id == head || $0.right?.id == head }) {
                                scroller.scrollTo(pair.id)
                            }
                        } else {
                            scroller.scrollTo(head)
                        }
                    }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            selection = DiffSelection.moved(
                selection, by: press.key == .upArrow ? -1 : 1, extending: press.modifiers.contains(.shift),
                in: selectableRows
            )
            return .handled
        }
        // ⇧Tab arrives as a tab with ⇧, or as the back-tab character.
        .onKeyPress(keys: [.tab, KeyEquivalent("\u{19}")]) { press in
            guard press.key != .tab || press.modifiers.contains(.shift) else { return .ignored }
            onLeave()
            return .handled
        }
        .onChange(of: focusRequests) {
            isFocused = true
            if selection == nil {
                selection = DiffSelection.moved(nil, by: 1, extending: false, in: selectableRows)
            }
        }
        .background {
            // The panel doesn't make Hoot the active app, so there's no Edit menu to carry these.
            Group {
                Button("Copy") { selection.map { DiffSelection.copy($0.text(in: selectableRows)) } }
                    .keyboardShortcut("c", modifiers: .command)
                    .disabled(selection == nil)
                Button("Select All") {
                    selection = DiffSelection.all(selectableRows)
                    isFocused = true
                }
                .keyboardShortcut("a", modifiers: .command)
            }
            .hidden()
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Lines")
    }

    /// A click: selects the line, or extends the selection to it with ⇧.
    private func select(_ id: Int, extending: Bool) {
        if extending, let selection {
            self.selection = DiffSelection(anchor: selection.anchor, head: id)
        } else {
            selection = DiffSelection(id)
        }
        isFocused = true
    }

    /// The context menu's Copy: the selection when the line is in it, otherwise that line alone.
    private func copy(_ id: Int, in lines: [DiffRow]) {
        let copied = selection.flatMap { $0.contains(id) ? $0 : nil } ?? DiffSelection(id)
        DiffSelection.copy(copied.text(in: lines))
    }
}

/// The rows without the scroll view: `DiffView`'s content, and what the gallery renders.
public struct DiffLines: View {
    let rows: [DiffRow]
    let numberWidth: CGFloat
    let codeWidth: CGFloat
    /// The rows' fills reach at least this far: the width of the scroll view they're in.
    let minWidth: CGFloat
    let selection: DiffSelection?
    /// A click on a line: its id, and whether ⇧ was down.
    let onSelect: ((Int, Bool) -> Void)?
    let onCopy: ((Int) -> Void)?

    static let rowHeight: CGFloat = 16
    static let hunkHeight: CGFloat = 24
    static let markerWidth: CGFloat = 18
    static let tabWidth = 4

    public init(
        _ rows: [DiffRow],
        minWidth: CGFloat = 0,
        selection: DiffSelection? = nil,
        onSelect: ((Int, Bool) -> Void)? = nil,
        onCopy: ((Int) -> Void)? = nil
    ) {
        self.rows = rows
        self.minWidth = minWidth
        self.selection = selection
        self.onSelect = onSelect
        self.onCopy = onCopy
        let digits = String(rows.lazy.map { max($0.oldNumber ?? 0, $0.newNumber ?? 0) }.max() ?? 0).count
        let advance = Self.characterWidth
        numberWidth = CGFloat(max(digits, 2)) * advance + HootSpace.s8
        let longest = rows.lazy.map(Self.textWidth).max() ?? 0
        codeWidth = longest * advance + HootSpace.s16
    }

    /// The width of one SF Mono character at the code size.
    static let characterWidth: CGFloat = {
        let font = NSFont.monospacedSystemFont(ofSize: HootType.code.size, weight: .regular)
        return ("0" as NSString).size(withAttributes: [.font: font]).width
    }()

    /// How many characters wide a row's text is. A hunk's header counts too, with its function, so
    /// a long one scrolls into view rather than being cut off.
    static func textWidth(_ row: DiffRow) -> CGFloat {
        switch row.kind {
        case .hunk:
            let detail = row.detail.isEmpty ? 0 : row.detail.count + 1
            return CGFloat(row.text.count + detail) + HootSpace.s8 / characterWidth
        case .noNewline:
            return 0
        default:
            return CGFloat(displayText(row.text).count + (row.showsCR ? 2 : 0))
        }
    }

    static func displayText(_ text: String) -> String {
        text.contains("\t") ? text.replacingOccurrences(of: "\t", with: String(repeating: " ", count: tabWidth)) : text
    }

    /// The height of every row together: what the lines need without scrolling vertically.
    var contentHeight: CGFloat {
        rows.reduce(0) { $0 + ($1.kind == .hunk ? Self.hunkHeight : Self.rowHeight) }
    }

    /// Everything but the code: two number columns and the marker.
    var gutterWidth: CGFloat {
        numberWidth * 2 + Self.markerWidth
    }

    public var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                switch row.kind {
                case .hunk: hunk(row)
                case .noNewline: noNewline(row)
                default: line(row)
                }
            }
        }
        .frame(width: max(minWidth, gutterWidth + codeWidth), alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Changed lines")
    }

    private func line(_ row: DiffRow) -> some View {
        let isSelected = selection?.contains(row.id) == true
        return HStack(spacing: 0) {
            number(row.oldNumber)
            number(row.newNumber)
            Text(marker(row.kind))
                .foregroundStyle(markerColor(row.kind))
                .frame(width: Self.markerWidth)
            HStack(spacing: 0) {
                Text(Self.displayText(row.text))
                    .foregroundStyle(HootColor.textPrimary)
                if row.showsCR {
                    Text(" ␍").foregroundStyle(HootColor.diffGutterText)
                }
            }
            .fixedSize()
            Spacer(minLength: 0)
        }
        .font(HootType.code.font)
        .frame(height: Self.rowHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Selected: a tint over the line's fill and a bar at the leading edge, so it isn't colour alone.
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
            onSelect?(row.id, NSEvent.modifierFlags.contains(.shift))
        }
        .contextMenu {
            if let onCopy {
                Button("Copy") { onCopy(row.id) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilityLabel)
        .accessibilityAddTraits(isSelected ? [.isStaticText, .isSelected] : .isStaticText)
    }

    private func number(_ value: Int?) -> some View {
        Text(value.map(String.init) ?? "")
            .foregroundStyle(HootColor.diffGutterText)
            .frame(width: numberWidth, alignment: .trailing)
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
        .fixedSize()
        .padding(.leading, gutterWidth)
        .frame(height: Self.hunkHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HootColor.diffHunkFill)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilityLabel)
        .accessibilityAddTraits(.isStaticText)
    }

    private func noNewline(_ row: DiffRow) -> some View {
        Text("No newline at end of file")
            .font(HootType.meta.font)
            .italic()
            .foregroundStyle(HootColor.diffGutterText)
            .padding(.leading, gutterWidth)
            .frame(height: Self.rowHeight)
            .accessibilityLabel(row.text.isEmpty ? "No newline at end of file" : row.text)
    }

    private func marker(_ kind: DiffRow.Kind) -> String {
        switch kind {
        case .added: "+"
        case .removed: "−"
        default: ""
        }
    }

    private func markerColor(_ kind: DiffRow.Kind) -> Color {
        kind == .added ? HootColor.success : HootColor.danger
    }

    private func fill(_ kind: DiffRow.Kind) -> Color {
        switch kind {
        case .added: HootColor.diffAddedFill
        case .removed: HootColor.diffRemovedFill
        default: .clear
        }
    }
}
