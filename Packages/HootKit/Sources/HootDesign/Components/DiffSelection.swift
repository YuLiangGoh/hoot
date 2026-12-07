import AppKit

/// The lines selected in a diff, for copying: whole lines, from where the selection started (`anchor`)
/// to where it was extended (`head`). Rows are named by `DiffRow.id`; hunk headers and "No newline at
/// end of file" can be inside the range but are never copied, and are skipped when moving.
public struct DiffSelection: Equatable, Sendable {
    public var anchor: Int
    public var head: Int

    public init(_ id: Int) {
        anchor = id
        head = id
    }

    public init(anchor: Int, head: Int) {
        self.anchor = anchor
        self.head = head
    }

    public var range: ClosedRange<Int> {
        min(anchor, head) ... max(anchor, head)
    }

    public func contains(_ id: Int) -> Bool {
        range.contains(id)
    }

    /// Lines of code can be selected; hunk headers and notes can't.
    public static func isSelectable(_ row: DiffRow) -> Bool {
        switch row.kind {
        case .context, .added, .removed: true
        case .hunk, .noNewline: false
        }
    }

    /// ↑ or ↓ (`offset` -1 or 1): the next line in that direction, or the same one at either end.
    /// With `extending` (⇧), the anchor stays. With nothing selected, the first line (or the last, going up).
    public static func moved(
        _ selection: DiffSelection?, by offset: Int, extending: Bool, in rows: [DiffRow]
    ) -> DiffSelection? {
        let lines = rows.filter(isSelectable)
        guard let selection else {
            return (offset < 0 ? lines.last : lines.first).map { DiffSelection($0.id) }
        }
        let next = offset < 0
            ? lines.last { $0.id < selection.head }
            : lines.first { $0.id > selection.head }
        guard let next else { return selection }
        return extending ? DiffSelection(anchor: selection.anchor, head: next.id) : DiffSelection(next.id)
    }

    /// ⌘A: every line. `nil` when there are none.
    public static func all(_ rows: [DiffRow]) -> DiffSelection? {
        let lines = rows.filter(isSelectable)
        guard let first = lines.first, let last = lines.last else { return nil }
        return DiffSelection(anchor: first.id, head: last.id)
    }

    /// The selected lines' code, one per line, without line numbers or `+`/`−`. Tabs stay tabs.
    public func text(in rows: [DiffRow]) -> String {
        rows.filter { contains($0.id) && Self.isSelectable($0) }.map(\.text).joined(separator: "\n")
    }

    /// Puts `text` on the clipboard.
    @MainActor
    public static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
