import SwiftUI

/// What Hoot is doing, acted out by the owl in place of a spinner.
public enum OwlActivity: Sendable, CaseIterable {
    /// Reading statuses: the head tilts slowly from side to side, with a blink now and then.
    case working
    /// Fetching: it looks back, then ahead, watching for news.
    case fetch
    /// Pulling: it flies in and lands, and the branch dips.
    case pull
    /// Pushing: it takes off and flies away with your commits.
    case push
    /// Committing: a hop and a peck, and a commit lands on the branch.
    case commit
    /// Discarding: it shakes its head.
    case discard
    /// Merging: it looks from one commit to the other, and they become one.
    case merge
    /// Stashing: it tucks your changes under its wing.
    case stash
    /// Switching branches: it hops up, turns, and lands.
    case switchBranch

    /// Seconds before the animation repeats.
    var period: TimeInterval {
        switch self {
        case .working: 3.2
        case .fetch: 2.8
        case .pull, .push: 2.4
        case .commit: 2
        case .discard: 1.4
        case .merge: 2.6
        case .stash: 2.2
        case .switchBranch: 1.8
        }
    }

    /// The part of the period after which the story is told; nil when there's none to finish.
    private var finish: Double? {
        switch self {
        case .working, .fetch: nil
        case .pull: 0.68
        case .push, .stash: 0.9
        case .commit: 0.7
        case .discard: 0.66
        case .merge: 0.85
        case .switchBranch: 0.8
        }
    }

    /// The moment to stop when the action ended `elapsed` seconds into the animation: the end of the
    /// round that's playing.
    func ending(after elapsed: TimeInterval) -> TimeInterval {
        guard let finish else { return elapsed }
        let round = (elapsed / period).rounded(.down) * period
        return max(elapsed, round + finish * period)
    }
}

extension OwlPose {
    /// The pose `time` seconds after the activity began. It loops.
    static func at(_ time: TimeInterval, for activity: OwlActivity) -> OwlPose {
        let phase = max(0, time).truncatingRemainder(dividingBy: activity.period) / activity.period
        switch activity {
        case .working: return working(phase)
        case .fetch: return fetching(phase)
        case .pull: return landing(phase, time: time)
        case .push: return takingOff(phase, time: time)
        case .commit: return pecking(phase)
        case .discard: return shaking(phase)
        case .merge: return merging(phase)
        case .stash: return tucking(phase)
        case .switchBranch: return hoppingOver(phase, time: time)
        }
    }

    /// Still frame for Reduce Motion: the pose that says the most about the activity.
    static func still(for activity: OwlActivity) -> OwlPose {
        switch activity {
        case .pull: OwlState.pull.pose
        case .push: OwlState.push.pose
        case .commit, .merge: OwlPose(commit: 1)
        case .working, .fetch, .discard, .stash, .switchBranch: OwlPose()
        }
    }

    private static func working(_ phase: Double) -> OwlPose {
        OwlPose(
            headTilt: CGFloat(sin(phase * 2 * .pi)) * 9,
            lid: along([(0, 0), (0.44, 0), (0.47, 1), (0.5, 0), (1, 0)], phase)
        )
    }

    private static func fetching(_ phase: Double) -> OwlPose {
        let side = along([(0, 0), (0.12, -1), (0.38, -1), (0.55, 1), (0.85, 1), (1, 0)], phase)
        return OwlPose(
            headTilt: side * 10,
            turn: side < 0 ? side * 52 : side * 10,
            look: CGPoint(x: side * 8, y: 0),
            lid: along([(0, 0), (0.43, 0), (0.46, 1), (0.49, 0), (1, 0)], phase)
        )
    }

    private static func takingOff(_ phase: Double, time: TimeInterval) -> OwlPose {
        let isAway = phase > 0.1 && phase < 0.62
        let crouch = along([(0, 0), (0.08, 1), (0.14, 0), (1, 0)], phase)
        return OwlPose(
            look: CGPoint(x: 4, y: -14),
            wing: isAway ? flap(time) : along([(0, 40), (0.1, 95), (0.62, 0), (0.9, 0), (1, 40)], phase),
            isFlying: isAway,
            lift: CGPoint(
                x: along([(0, 0), (0.12, 0), (0.6, 70), (0.62, 0), (1, 0)], phase),
                y: crouch * 22 + along([(0, 0), (0.12, 0), (0.6, -980), (0.62, 0), (1, 0)], phase)
            ),
            scale: CGSize(width: 1, height: 1 - crouch * 0.06),
            // Out of sight above, then back on its perch for the next commits.
            opacity: along([(0, 1), (0.56, 1), (0.6, 0), (0.78, 0), (0.88, 1), (1, 1)], phase)
        )
    }

    private static func landing(_ phase: Double, time: TimeInterval) -> OwlPose {
        let isInAir = phase < 0.4
        // Slowing down as it comes in; in sight at once, since a pull can be quick.
        let away = CGFloat(pow(max(0, 1 - phase / 0.38), 2))
        let give = along([(0, 0), (0.36, 0), (0.44, 1), (0.55, -0.25), (0.63, 0), (1, 0)], phase)
        return OwlPose(
            look: CGPoint(x: 4, y: 10),
            wing: isInAir ? flap(time) : along([(0, 90), (0.4, 90), (0.52, 0), (1, 0)], phase),
            isFlying: isInAir,
            lift: CGPoint(
                x: -80 * away,
                y: -880 * away + max(0, give) * 20
            ),
            scale: CGSize(width: 1, height: 1 - max(0, give) * 0.06),
            opacity: along([(0, 1), (0.93, 1), (1, 0)], phase),
            branchDip: give * 2.4
        )
    }

    private static func pecking(_ phase: Double) -> OwlPose {
        OwlPose(
            headTilt: along([(0, 0), (0.22, 0), (0.32, 12), (0.5, 0), (1, 0)], phase),
            lift: CGPoint(x: 0, y: along([(0, 0), (0.1, -70), (0.2, 0), (1, 0)], phase)),
            lean: along([(0, 0), (0.22, 0), (0.32, 13), (0.5, 0), (1, 0)], phase),
            commit: along([(0, 0), (0.3, 0), (0.38, 1.18), (0.48, 1), (0.92, 1), (1, 0)], phase)
        )
    }

    private static func shaking(_ phase: Double) -> OwlPose {
        let side = phase < 0.65 ? CGFloat(sin(phase / 0.65 * 3 * 2 * .pi)) : 0
        return OwlPose(headTilt: side * 6, turn: side < 0 ? side * 44 : side * 10, look: CGPoint(x: side * 8, y: 0))
    }

    private static func merging(_ phase: Double) -> OwlPose {
        let down = along([(0, 0), (0.14, 1), (0.28, 1), (0.4, 0), (1, 0)], phase)
        let ahead = along([(0, 0), (0.28, 0), (0.42, 1), (0.5, 1), (0.64, 0), (1, 0)], phase)
        return OwlPose(
            headTilt: down * 17 - ahead * 5,
            look: CGPoint(x: (down + ahead) * 7, y: down * 15 - ahead * 4),
            lean: down * 8 + ahead * 6,
            commit: along([(0, 0), (0.46, 0), (0.54, 1.18), (0.64, 1), (0.92, 1), (1, 0)], phase)
        )
    }

    private static func tucking(_ phase: Double) -> OwlPose {
        let open = along([(0, 0), (0.18, 1), (0.42, 1), (0.6, 0), (1, 0)], phase)
        let tuck = along([(0, 0), (0.12, 0), (0.34, 1), (0.5, 1), (0.74, 0), (1, 0)], phase)
        return OwlPose(
            headTilt: -tuck * 14,
            headDrop: tuck * 62,
            turn: -tuck * 50,
            look: CGPoint(x: -tuck * 12, y: tuck * 12),
            lid: along([(0, 0), (0.78, 0), (0.83, 1), (0.88, 0), (1, 0)], phase),
            wing: open * 78
        )
    }

    private static func hoppingOver(_ phase: Double, time: TimeInterval) -> OwlPose {
        let isInAir = phase > 0.12 && phase < 0.56
        let give = along([(0, 0), (0.54, 0), (0.62, 1), (0.74, 0), (1, 0)], phase)
        let back = along([(0, 0), (0.12, 0), (0.28, 1), (0.42, 1), (0.6, 0), (1, 0)], phase)
        return OwlPose(
            headTilt: -back * 6,
            turn: -back * 50,
            wing: isInAir ? flap(time) : along([(0, 0), (0.12, 60), (0.56, 60), (0.68, 0), (1, 0)], phase),
            isFlying: isInAir,
            lift: CGPoint(x: 0, y: along([(0, 0), (0.12, 0), (0.34, -190), (0.56, 0), (1, 0)], phase) + give * 16),
            scale: CGSize(width: 1, height: 1 - give * 0.06),
            branchDip: give * 2
        )
    }

    /// Wing beats, about two and a half a second.
    private static func flap(_ time: TimeInterval) -> CGFloat {
        62 + CGFloat(cos(time * 2 * .pi / 0.4)) * 42
    }

    /// The value at `phase` along keyframes of (phase, value), eased between each two.
    static func along(_ keys: [(Double, CGFloat)], _ phase: Double) -> CGFloat {
        guard let next = keys.firstIndex(where: { $0.0 > phase }), next > 0 else {
            return phase < keys[0].0 ? keys[0].1 : keys[keys.count - 1].1
        }
        let before = keys[next - 1], after = keys[next]
        let step = (phase - before.0) / (after.0 - before.0)
        return before.1 + (after.1 - before.1) * CGFloat(step * step * (3 - 2 * step))
    }
}

/// The owl acting out an activity, in the current foreground colour: it replaces the spinner beside
/// "Pulling…", "Pushing…" and the rest. Under Reduce Motion it holds still.
public struct OwlActivityView: View {
    let activity: OwlActivity
    let height: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date.now

    public init(_ activity: OwlActivity, height: CGFloat = 14) {
        self.activity = activity
        self.height = height
    }

    public var body: some View {
        Group {
            if reduceMotion {
                OwlCanvas(pose: OwlPose.still(for: activity), height: height)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                    OwlCanvas(pose: OwlPose.at(context.date.timeIntervalSince(start), for: activity), height: height)
                }
            }
        }
        .onChange(of: activity) { start = .now }
        .accessibilityHidden(true)
    }
}
