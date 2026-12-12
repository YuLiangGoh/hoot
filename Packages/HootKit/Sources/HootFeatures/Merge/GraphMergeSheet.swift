import HootDesign
import SwiftUI

/// The merge sheet in the graph window (Phase 22).
struct GraphMergeSheet: View {
    enum Field: Hashable {
        case message
    }

    let model: GraphModel
    let sheet: MergeSheetModel
    @FocusState private var focus: Field?

    var body: some View {
        MergeSheetView(
            sheet: sheet,
            style: .sheet,
            focus: $focus,
            messageFocus: .message,
            focusRequests: 0,
            onCancel: { model.closeMerge() },
            onMerge: { model.performMerge(stashingChanges: $0) }
        )
        .padding(HootSpace.s16)
        .frame(width: 460)
        .background(HootColor.background)
    }
}
