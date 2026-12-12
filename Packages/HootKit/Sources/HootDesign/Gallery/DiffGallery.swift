import SwiftUI

/// The side panel's diff: header, lines of every kind, and the notices shown instead of lines.
struct DiffGallery: View {
    /// The card's width, for the side-by-side columns: they wrap, so they size their own height.
    @State private var sideBySideWidth: CGFloat = 0
    static let rows: [DiffRow] = {
        var rows: [DiffRow] = []
        func add(_ kind: DiffRow.Kind, _ old: Int?, _ new: Int?, _ text: String, showsCR: Bool = false) {
            rows.append(DiffRow(id: rows.count, kind: kind, oldNumber: old, newNumber: new, text: text, showsCR: showsCR))
        }
        rows.append(DiffRow(
            id: 0, kind: .hunk, newNumber: 12, text: "@@ -12,7 +12,8 @@", detail: "export async function loadUser(id) {",
            newCount: 8
        ))
        add(.context, 12, 12, "  const cached = cache.get(id)")
        add(.context, 13, 13, "  if (cached) return cached")
        add(.removed, 14, nil, "  const user = await db.users.find(id)")
        add(.added, nil, 14, "  const user = await db.users.findOne({ id, deleted: false })")
        add(.added, nil, 15, "  if (!user) throw new NotFound(`user ${id}`)")
        add(.context, 15, 16, "")
        add(.context, 16, 17, "\tcache.set(id, user)")
        add(.context, 17, 18, "  return user")
        rows.append(DiffRow(id: rows.count, kind: .hunk, newNumber: 96, text: "@@ -95,3 +96,3 @@", newCount: 3))
        add(.context, 95, 96, "}")
        add(.removed, 96, nil, "export default loadUser", showsCR: true)
        add(.added, nil, 97, "export default loadUser")
        rows.append(DiffRow(id: rows.count, kind: .noNewline))
        return rows
    }()

    static let targets = [
        OpenTarget(id: "code", title: "Open in VS Code"),
        OpenTarget(id: "xcode", title: "Open in Xcode"),
        OpenTarget(id: "default", title: "Open with Default App"),
        OpenTarget(id: "finder", title: "Show in Finder"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Caption(
                "Header (Open: a click opens in the usual editor, the arrow lists the others) · "
                    + "hunk with its function · context · removed · added · blank line · tab · "
                    + "a change of line ending (␍) · no newline at end · two lines selected (click, ⇧-click, ⌘C)",
                first: true
            )
            VStack(spacing: 0) {
                DiffHeader(
                    path: "src/routes/user.ts", status: .modified, additions: 3, deletions: 2,
                    openTargets: Self.targets, onOpen: { _ in }, onClose: {}
                )
                Divider().overlay(HootColor.separator)
                // Scrolls sideways like the side panel; vertical scrolling stays with the gallery.
                let lines = DiffLines(Self.rows)
                GeometryReader { proxy in
                    ScrollView(.horizontal) {
                        DiffLines(Self.rows, minWidth: proxy.size.width, selection: DiffSelection(anchor: 3, head: 4))
                    }
                }
                .frame(height: lines.contentHeight)
                .padding(.vertical, HootSpace.s4)
            }
            .hootGlass(.raised, cornerRadius: HootRadius.md)
            Caption(
                "Side by side (⇧⌘D): before and after, a blank facing extra lines, changed characters tinted "
                    + "and underlined, a line selected in the new file's column"
            )
            VStack(spacing: 0) {
                DiffHeader(
                    path: "src/routes/user.ts", status: .modified, additions: 3, deletions: 2,
                    openTargets: Self.targets, onOpen: { _ in }, onClose: {}, layout: .sideBySide
                )
                Divider().overlay(HootColor.separator)
                SideBySideLines(
                    SideBySideRows.make(Self.rows), minWidth: sideBySideWidth, selection: DiffSelection(4), selectedSide: .right
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { sideBySideWidth = $0 }
                .padding(.vertical, HootSpace.s4)
            }
            .hootGlass(.raised, cornerRadius: HootRadius.md)
            Caption("Renamed, with the old path")
            DiffHeader(
                path: "docs/guides/getting-started.md", oldPath: "docs/setup.md", status: .renamed,
                additions: 4, deletions: 1, openTargets: Self.targets, onOpen: { _ in }, onClose: {}
            )
            .hootGlass(.raised, cornerRadius: HootRadius.md)
            Caption("Instead of lines: binary · too large · conflict · submodule · mode only")
            VStack(spacing: HootSpace.s8) {
                notice(DiffNotice(systemImage: "doc.richtext", title: "Binary file", detail: "48 KB → 52 KB"))
                notice(DiffNotice(
                    systemImage: "text.alignleft", title: "This diff is too large to show here",
                    detail: "8,214 lines changed.", openTargets: Self.targets
                ))
                notice(DiffNotice(
                    systemImage: "exclamationmark.triangle", title: "Resolve the conflict in your editor",
                    detail: "Then come back to commit it.", openTargets: Self.targets
                ))
                notice(DiffNotice(
                    systemImage: "shippingbox", title: "Submodule", detail: "Commit a1b2c3d → e4f5a6b"
                ))
                notice(DiffNotice(
                    systemImage: "lock.open", title: "Only the file mode changed", detail: "Now executable (100644 → 100755)"
                ))
            }
        }
    }

    private func notice(_ view: DiffNotice) -> some View {
        view
            .frame(height: 120)
            .hootGlass(.raised, cornerRadius: HootRadius.md)
    }
}
