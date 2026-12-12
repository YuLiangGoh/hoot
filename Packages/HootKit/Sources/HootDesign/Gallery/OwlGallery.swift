import SwiftUI

/// Every act and idle movement of the owl, playing.
struct OwlGallery: View {
    @State private var start = Date.now

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
            OwlGalleryFrame(time: context.date.timeIntervalSince(start))
        }
    }
}

/// The owl gallery at one moment.
struct OwlGalleryFrame: View {
    /// The pause between two plays of an idle movement.
    private static let rest: TimeInterval = 1
    let time: TimeInterval
    var columns = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Caption("While something runs")
            grid(OwlActivity.allCases.map { Moment(name: "\($0)", pose: OwlPose.at(time, for: $0)) })
            ForEach(OwlState.allCases, id: \.self) { state in
                Caption("Now and then while \(state.rawValue)")
                grid(OwlGesture.idle(in: state).map { gesture in
                    let moment = time.truncatingRemainder(dividingBy: gesture.duration + Self.rest)
                    return Moment(name: "\(gesture)", pose: gesture.pose(at: moment, on: state.pose), isError: state == .error)
                })
            }
            Caption("Once: the popover opens, everything is clean after an action")
            grid([OwlGesture.wave, .cheer].map { gesture in
                let moment = time.truncatingRemainder(dividingBy: gesture.duration + Self.rest)
                return Moment(name: "\(gesture)", pose: gesture.pose(at: moment, on: OwlPose()))
            })
        }
    }

    private struct Moment {
        let name: String
        let pose: OwlPose
        var isError = false
    }

    private func grid(_ owls: [Moment]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(Array(stride(from: 0, to: owls.count, by: columns)), id: \.self) { first in
                GridRow {
                    ForEach(owls[first ..< min(first + columns, owls.count)], id: \.name) { owl in
                        VStack(spacing: 4) {
                            OwlCanvas(pose: owl.pose, height: 44, commit: owl.isError ? HootColor.danger : nil)
                                .clipped()
                            Text(owl.name)
                                .font(HootType.meta.font)
                                .foregroundStyle(HootColor.textSecondary)
                        }
                        .frame(width: 84)
                    }
                }
            }
        }
        .foregroundStyle(HootColor.textPrimary)
    }
}
