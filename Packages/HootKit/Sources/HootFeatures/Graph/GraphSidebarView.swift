import HootDesign
import HootGit
import SwiftUI

/// Left pane of the full graph window: checkboxes for local branches, remote branches grouped by remote, and tags.
struct GraphSidebarView: View {
    let model: GraphModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Refs")
                    .font(HootType.section.font)
                    .foregroundStyle(HootColor.textSecondary)
                Spacer()
                if !model.isShowingAllRefs {
                    Button("Show All") {
                        model.showAllRefs()
                    }
                    .buttonStyle(.plain)
                    .font(HootType.label.font)
                    .foregroundStyle(HootColor.accentText)
                    .accessibilityIdentifier("graph-show-all-refs")
                }
            }
            .padding(.horizontal, HootSpace.s12)
            .padding(.vertical, HootSpace.s8)

            Rectangle()
                .fill(HootColor.separator)
                .frame(height: 0.5)

            ScrollView {
                VStack(alignment: .leading, spacing: HootSpace.s12) {
                    if !model.localBranches.isEmpty {
                        refSection(title: "Branches", refs: model.localBranches)
                    }
                    ForEach(model.remoteGroups, id: \.remote) { group in
                        refSection(title: group.remote, refs: group.refs)
                    }
                    if !model.tags.isEmpty {
                        refSection(title: "Tags", refs: model.tags)
                    }
                    if model.graphRefs.refs.isEmpty, !model.isLoading {
                        Text("No branches or tags yet.")
                            .font(HootType.meta.font)
                            .foregroundStyle(HootColor.textSecondary)
                            .padding(.horizontal, HootSpace.s12)
                            .padding(.top, HootSpace.s8)
                    }
                }
                .padding(.vertical, HootSpace.s8)
            }
        }
        .frame(minWidth: 160, idealWidth: 200, maxWidth: 300, maxHeight: .infinity)
        .background(HootColor.surfaceSecondary.opacity(0.45))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("graph-sidebar")
    }

    private func refSection(title: String, refs: [GraphRef]) -> some View {
        VStack(alignment: .leading, spacing: HootSpace.s2) {
            Text(title)
                .font(HootType.section.font)
                .foregroundStyle(HootColor.textSecondary)
                .padding(.horizontal, HootSpace.s12)
                .padding(.bottom, HootSpace.s2)

            ForEach(refs) { ref in
                GraphSidebarRefRow(
                    ref: ref,
                    isChecked: model.isRefVisible(ref.fullName),
                    onToggle: { model.toggleRef(ref.fullName) },
                    onShowOnly: { model.showOnlyRef(ref.fullName) }
                )
            }
        }
    }
}

private struct GraphSidebarRefRow: View {
    let ref: GraphRef
    let isChecked: Bool
    let onToggle: () -> Void
    let onShowOnly: () -> Void
    @State private var isHovered = false

    private var displayName: String {
        switch ref.kind {
        case .localBranch, .tag:
            ref.name
        case let .remoteBranch(_, shortName):
            shortName
        }
    }

    var body: some View {
        HStack(spacing: HootSpace.s6) {
            Button(action: onToggle) {
                HStack(spacing: HootSpace.s6) {
                    Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                        .font(.system(size: 12))
                        .foregroundStyle(isChecked ? HootColor.accent : HootColor.textTertiary)
                    Text(displayName)
                        .font(ref.isHead ? HootType.path.font.weight(.semibold) : HootType.path.font)
                        .foregroundStyle(isChecked ? HootColor.textPrimary : HootColor.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if ref.isHead {
                        Text("HEAD")
                            .font(HootType.mono.font)
                            .foregroundStyle(HootColor.accentText)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(displayName), \(isChecked ? "shown" : "hidden")")
            .accessibilityIdentifier("graph-ref-\(ref.fullName)")
        }
        .padding(.horizontal, HootSpace.s12)
        .padding(.vertical, HootSpace.s4)
        .background(isHovered ? HootColor.fillHover : Color.clear)
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("Show Only \(displayName)") { onShowOnly() }
        }
    }
}
