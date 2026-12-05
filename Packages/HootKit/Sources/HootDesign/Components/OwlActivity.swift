import SwiftUI

/// What Hoot is doing, acted out by the owl in place of a spinner.
public enum OwlActivity: Sendable, CaseIterable {
    /// Reading statuses: the eyes roll slowly around, with a blink now and then.
    case working
    /// Fetching: the eyes scan left and right, watching for news.
    case fetch
    /// Pulling: looking down, an arrow bobbing down.
    case pull
    /// Pushing: looking up, an arrow bobbing up.
    case push
    /// Committing: a nod and a blink.
    case commit
    /// Discarding: the eyes shake, "no".
    case discard

    var arrow: OwlState? {
        switch self {
        case .pull: .pull
        case .push: .push
        default: nil
        }
    }
}

/// One frame of the owl in motion: where the pupils look, how far the eyes are closed, and how far
/// the whole owl and its arrow have moved.
struct OwlPose: Equatable {
    var look = CGPoint.zero
    /// 0 open, 1 shut.
    var lid: CGFloat = 0
    var nod: CGFloat = 0
    var arrowOffset: CGFloat = 0

    /// The pose at `time` seconds. Every activity loops, so the time can be any clock.
    static func at(_ time: TimeInterval, for activity: OwlActivity) -> OwlPose {
        let reach: CGFloat = 0.8 // pupils stay inside the eye rings
        var pose = OwlPose()
        switch activity {
        case .working:
            let angle = time * 2 * .pi / 2.4
            pose.look = CGPoint(x: cos(angle) * reach, y: sin(angle) * reach * 0.8)
            pose.lid = blink(time, every: 2.4)
        case .fetch:
            pose.look.x = CGFloat(sin(time * 2 * .pi / 1.6)) * reach
            pose.lid = blink(time + 0.8, every: 3.2)
        case .pull, .push:
            let down: CGFloat = activity == .pull ? 1 : -1
            pose.look.y = down * reach
            pose.arrowOffset = down * CGFloat(abs(sin(time * .pi / 0.7))) * 1.6
        case .commit:
            let phase = time.truncatingRemainder(dividingBy: 1.2) / 1.2
            pose.nod = CGFloat(max(0, sin(phase * 2 * .pi))) * 1.2
            pose.lid = blink(time + 0.3, every: 1.2)
            pose.look.y = pose.nod * 0.4
        case .discard:
            pose.look.x = CGFloat(sin(time * 2 * .pi / 0.5)) * reach
        }
        return pose
    }

    /// Still frame for Reduce Motion: looking the way the activity goes.
    static func still(for activity: OwlActivity) -> OwlPose {
        switch activity {
        case .pull: OwlPose(look: CGPoint(x: 0, y: 0.8))
        case .push: OwlPose(look: CGPoint(x: 0, y: -0.8))
        default: OwlPose()
        }
    }

    /// A quick blink (0.18 s) once every `period` seconds.
    private static func blink(_ time: TimeInterval, every period: TimeInterval) -> CGFloat {
        let into = time.truncatingRemainder(dividingBy: period)
        let length = 0.18
        return into < length ? CGFloat(sin(into / length * .pi)) : 0
    }
}

/// The owl acting out an activity, in the current foreground colour: it replaces the spinner beside
/// "Pulling…", "Pushing…" and the rest. Under Reduce Motion it holds still.
public struct OwlActivityView: View {
    let activity: OwlActivity
    let height: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ activity: OwlActivity, height: CGFloat = 14) {
        self.activity = activity
        self.height = height
    }

    public var body: some View {
        Group {
            if reduceMotion {
                canvas(OwlPose.still(for: activity))
            } else {
                TimelineView(.animation) { context in
                    canvas(OwlPose.at(context.date.timeIntervalSinceReferenceDate, for: activity))
                }
            }
        }
        .frame(width: height * (activity.arrow?.unitWidth ?? 18) / 18, height: height)
        .accessibilityHidden(true)
    }

    private func canvas(_ pose: OwlPose) -> some View {
        Canvas { context, size in
            context.scaleBy(x: size.height / 18, y: size.height / 18)
            let style = StrokeStyle(lineWidth: OwlDrawing.strokeWidth + 0.2, lineCap: .round, lineJoin: .round)
            for part in OwlDrawing.parts(pose: pose, arrow: activity.arrow) {
                switch part.style {
                case .stroke: context.stroke(part.path, with: .foreground, style: style)
                case .fill, .errorDot: context.fill(part.path, with: .foreground)
                }
            }
        }
    }
}
