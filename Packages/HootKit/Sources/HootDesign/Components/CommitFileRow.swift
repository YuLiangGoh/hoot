import SwiftUI

/// One file a commit changed: status marker, path, line counts and a chevron, as it opens its diff.
public struct CommitFileRow: View {
    let model: FileRowModel
    let isFocused: Bool
    let onSelect: () -> Void
    @Environment(\.hootForcedInteraction) private var forced
    @State private var isHovered = false

    public init(_ model: FileRowModel, isFocused: Bool = false, onSelect: @escaping () -> Void = {}) {
        self.model = model
        self.isFocused = isFocused
        self.onSelect = onSelect
    }

    public var body: some View {
        let (directory, file) = model.directoryAndFile
        HStack(spacing: HootSpace.s8) {
            StatusMarker(model.status)
            HStack(spacing: 0) {
                Text(directory)
                    .foregroundStyle(HootColor.textSecondary)
                    .truncationMode(.tail)
                Text(file)
                    .foregroundStyle(HootColor.textPrimary)
                    .strikethrough(model.status == .deleted, color: HootColor.danger.opacity(0.6))
                    .layoutPriority(1)
            }
            .font(HootType.path.font)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let note = model.note {
                Text(note)
                    .font(HootType.meta.font)
                    .foregroundStyle(HootColor.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            HStack(spacing: HootSpace.s6) {
                if let additions = model.additions, additions > 0 {
                    Text("+\(additions)").foregroundStyle(HootColor.success)
                }
                if let deletions = model.deletions, deletions > 0 {
                    Text("−\(deletions)").foregroundStyle(HootColor.danger)
                }
            }
            .font(HootType.mono.font)
            .monospacedDigit()
            .accessibilityHidden(true)
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(HootColor.textTertiary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, HootSpace.s6)
        .frame(height: HootSize.fileRowHeight)
        .background(
            isHovered || forced == .hover ? HootColor.fillHover : .clear,
            in: RoundedRectangle(cornerRadius: HootRadius.sm)
        )
        .hootFocusRing(isFocused || forced == .focus, cornerRadius: HootRadius.sm, inset: 0)
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .trackingHover($isHovered)
        .help(model.note.map { "\(model.path)\n\($0)" } ?? model.path)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(model.status.name), \(model.path)\(model.note.map { ", \($0)" } ?? "")\(countsDescription)")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Shows the file’s diff")
        .accessibilityAction { onSelect() }
    }

    private var countsDescription: String {
        var parts: [String] = []
        if let additions = model.additions, additions > 0 {
            parts.append("\(additions) added")
        }
        if let deletions = model.deletions, deletions > 0 {
            parts.append("\(deletions) removed")
        }
        return parts.isEmpty ? "" : ", " + parts.joined(separator: ", ")
    }
}
