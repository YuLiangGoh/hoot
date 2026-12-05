import SwiftUI

/// What a file row shows. Built by the feature layer from Git's `FileChange`.
public struct FileRowModel: Sendable, Equatable, Identifiable {
    public var path: String
    public var status: FileStatus
    public var additions: Int?
    public var deletions: Int?
    /// A short tag after the path, e.g. "submodule".
    public var note: String?

    public var id: String {
        path
    }

    public init(path: String, status: FileStatus, additions: Int? = nil, deletions: Int? = nil, note: String? = nil) {
        self.path = path
        self.status = status
        self.additions = additions
        self.deletions = deletions
        self.note = note
    }

    /// "src/routes/" and "user.ts". The directory truncates; the filename never does.
    var directoryAndFile: (directory: String, file: String) {
        guard let slash = path.lastIndex(of: "/") else { return ("", path) }
        return (String(path[...slash]), String(path[path.index(after: slash)...]))
    }
}

/// One changed file: include-in-commit checkbox, status marker, path and line counts.
/// On hover the counts give way to Open and, set apart, Discard (which always confirms first).
///
/// The checkbox picks files for the next commit. It isn't a staging area: don't call it "stage".
public struct FileRow: View {
    let model: FileRowModel
    @Binding var isIncluded: Bool
    let openLabel: String
    let onOpen: () -> Void
    /// `nil` hides Discard, for changes Hoot can't undo (submodules).
    let onDiscard: (() -> Void)?

    @Environment(\.hootForcedInteraction) private var forced
    @State private var isHovered = false

    public init(
        _ model: FileRowModel,
        isIncluded: Binding<Bool>,
        openLabel: String = "Open",
        onOpen: @escaping () -> Void,
        onDiscard: (() -> Void)?
    ) {
        self.model = model
        _isIncluded = isIncluded
        self.openLabel = openLabel
        self.onOpen = onOpen
        self.onDiscard = onDiscard
    }

    private var showsActions: Bool {
        isHovered || forced == .hover
    }

    public var body: some View {
        let (directory, file) = model.directoryAndFile
        HStack(spacing: HootSpace.s8) {
            Toggle(isOn: $isIncluded) { Text("Include \(model.path) in commit") }
                .toggleStyle(.hootCheckbox)
                .frame(width: 16)
            StatusMarker(model.status)
                .opacity(isIncluded ? 1 : 0.6)
            HStack(spacing: 0) {
                Text(directory)
                    .foregroundStyle(HootColor.textSecondary)
                    .truncationMode(.tail)
                Text(file)
                    .foregroundStyle(isIncluded ? HootColor.textPrimary : HootColor.textSecondary)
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
                    .padding(.horizontal, HootSpace.s4)
                    .overlay(Capsule().strokeBorder(HootColor.separator, lineWidth: 0.5))
                    .fixedSize()
            }
            trailing
                .frame(minWidth: 52, alignment: .trailing)
        }
        .padding(.horizontal, HootSpace.s6)
        .frame(height: HootSize.fileRowHeight)
        .background(showsActions ? HootColor.fillHover : .clear, in: RoundedRectangle(cornerRadius: HootRadius.sm))
        .contentShape(Rectangle())
        .trackingHover($isHovered)
        .help(model.path)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(model.status.name), \(model.path)\(model.note.map { ", \($0)" } ?? "")\(countsDescription)")
    }

    @ViewBuilder private var trailing: some View {
        if showsActions {
            HStack(spacing: HootSpace.s2) {
                actionButton(
                    "arrow.up.right.square",
                    label: "\(openLabel) \(model.directoryAndFile.file)",
                    danger: false,
                    action: onOpen
                )
                if let onDiscard {
                    actionButton(
                        "arrow.uturn.backward",
                        label: "Discard changes to \(model.directoryAndFile.file)…",
                        danger: true,
                        action: onDiscard
                    )
                    .padding(.leading, HootSpace.s6)
                }
            }
        } else {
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
        }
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

    private func actionButton(_ symbol: String, label: String, danger: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(FileActionStyle(danger: danger))
        .help(label)
        .accessibilityLabel(label)
    }

    private struct FileActionStyle: ButtonStyle {
        let danger: Bool
        func makeBody(configuration: Configuration) -> some View {
            FileActionBody(configuration: configuration, danger: danger)
        }
    }

    private struct FileActionBody: View {
        let configuration: ButtonStyleConfiguration
        let danger: Bool
        @State private var isHovered = false

        var body: some View {
            let wash = danger ? HootColor.dangerFill : (configuration.isPressed ? HootColor.fillPressed : HootColor.fillHover)
            configuration.label
                .foregroundStyle(danger ? HootColor.danger : (isHovered ? HootColor.textPrimary : HootColor.textSecondary))
                .background(
                    isHovered || configuration.isPressed ? wash : .clear,
                    in: RoundedRectangle(cornerRadius: HootRadius.xs)
                )
                .trackingHover($isHovered)
        }
    }
}
