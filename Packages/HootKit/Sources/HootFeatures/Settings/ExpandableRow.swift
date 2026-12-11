import HootDesign
import SwiftUI

/// A Settings list (Repositories, Accounts): rows in a solid well that scrolls inside a fixed height,
/// so the pane and the window keep their size as rows open and close.
struct SettingsRowList<Content: View>: View {
    let identifier: String
    let label: String
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                content
            }
        }
        // The pane sits on glass, but the list keeps its solid well, as dense content should.
        .background(.background, in: RoundedRectangle(cornerRadius: HootRadius.sm))
        .overlay(RoundedRectangle(cornerRadius: HootRadius.sm).strokeBorder(.separator))
        .clipShape(RoundedRectangle(cornerRadius: HootRadius.sm))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }
}

/// One row of a `SettingsRowList`: a header that opens and closes the row's options right under it
/// (no selection, nothing shown elsewhere), and an optional accessory, such as a switch, that works
/// without opening the row.
struct ExpandableRow<Header: View, Accessory: View, Detail: View>: View {
    @Binding var isExpanded: Bool
    let identifier: String
    @ViewBuilder let header: Header
    @ViewBuilder let accessory: Accessory
    @ViewBuilder let detail: Detail

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: HootSpace.s8) {
                HStack(spacing: HootSpace.s8) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(HootColor.textSecondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 12)
                    header
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { isExpanded.toggle() }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
                .accessibilityAction { isExpanded.toggle() }
                .accessibilityIdentifier(identifier)
                accessory
            }
            .padding(.horizontal, HootSpace.s10)
            .padding(.vertical, HootSpace.s6)

            if isExpanded {
                detail
                    .padding(.leading, HootSpace.s10 + 12 + HootSpace.s8)
                    .padding(.trailing, HootSpace.s10)
                    .padding(.bottom, HootSpace.s10)
                    .transition(.opacity)
            }
            Divider()
        }
    }
}

extension ExpandableRow where Accessory == EmptyView {
    init(
        isExpanded: Binding<Bool>,
        identifier: String,
        @ViewBuilder header: () -> Header,
        @ViewBuilder detail: () -> Detail
    ) {
        self.init(
            isExpanded: isExpanded,
            identifier: identifier,
            header: header,
            accessory: { EmptyView() },
            detail: detail
        )
    }
}

extension Binding {
    /// Whether the row `id` is the one open: opening it closes the others, animated unless
    /// Reduce Motion is on.
    func isExpanded<ID: Equatable & Sendable>(_ id: ID, reduceMotion: Bool) -> Binding<Bool> where Value == ID? {
        Binding<Bool>(
            get: { wrappedValue == id },
            set: { isOpen in
                withAnimation(HootMotion.animation(HootMotion.expand, reduceMotion: reduceMotion)) {
                    wrappedValue = isOpen ? id : nil
                }
            }
        )
    }
}
