import SwiftUI

/// Decides what the owl does at each moment: it acts out what runs, then shows the state.
///
/// Git is often quicker than the owl, so an act always plays to its end, even when the action is
/// already done; the next one waits for it. A commit and push, however quick, shows both. Nothing
/// else waits for the owl: counts and buttons change as soon as Git is done.
public struct OwlStage: Equatable, Sendable {
    private enum Act: Equatable {
        case activity(OwlActivity)
        case settle(from: OwlPose)
        case gesture(OwlGesture, base: OwlPose)
    }

    /// The state the owl shows, or goes back to.
    public private(set) var state: OwlState
    private var act: Act?
    /// When `act` began.
    private var start: TimeInterval = 0
    /// When `act` ends, or nil while it repeats.
    private var end: TimeInterval?
    private var running: OwlActivity?
    private var queue: [OwlActivity] = []
    /// How far the z's have floated while the owl sleeps.
    private var drift: CGFloat = 0

    /// How long the owl takes to settle into a new state.
    static let settleDuration: TimeInterval = 0.35

    public init(_ state: OwlState) {
        self.state = state
    }

    /// False while the owl holds still: there's nothing to redraw.
    public var isMoving: Bool {
        act != nil
    }

    /// Whether it's making a small movement of its own, rather than showing something new.
    public var isFidgeting: Bool {
        if case .gesture = act {
            true
        } else {
            false
        }
    }

    /// What the owl is acting out, perhaps a moment after the action itself ended.
    public var activity: OwlActivity? {
        if case let .activity(activity) = act {
            activity
        } else {
            nil
        }
    }

    /// When to call `advance(to:)` next; nil when the owl holds still or repeats its act.
    var nextChange: TimeInterval? {
        act == nil ? nil : end
    }

    /// The error state's commit is red, except while the owl acts something out.
    var showsError: Bool {
        state == .error && activity == nil
    }

    /// Shows `newState`, and acts out `newActivity` for as long as it runs (nil: nothing runs).
    /// - Parameter now: Seconds, on any clock that the other calls use too.
    public mutating func show(_ newState: OwlState, activity newActivity: OwlActivity?, at now: TimeInterval) {
        advance(to: now)
        let before = pose(at: now), previous = state
        state = newState
        if newActivity != running {
            running = newActivity
            if let newActivity, newActivity != queue.last ?? activity {
                queue = (queue + [newActivity]).suffix(2)
            }
        }
        if newState == .error, previous != .error, running == nil {
            // Bad news doesn't wait for the act to end.
            queue = []
            begin(.settle(from: before), at: now)
        } else if activity != nil {
            updateEnd(at: now)
            advance(to: now)
        } else if !queue.isEmpty {
            begin(.activity(queue.removeFirst()), at: now)
            advance(to: now)
        } else if newState != previous {
            begin(.settle(from: before), at: now)
        }
    }

    /// Plays a gesture once, unless the owl is busy.
    public mutating func play(_ gesture: OwlGesture, at now: TimeInterval) {
        advance(to: now)
        guard act == nil else { return }
        begin(.gesture(gesture, base: restingPose), at: now)
    }

    /// The pose the owl holds when nothing else happens.
    private var restingPose: OwlPose {
        var pose = state.pose
        pose.dozeDrift = pose.doze > 0 ? drift : 0
        return pose
    }

    /// Whether it's asleep and nothing else happens: then its z's keep floating.
    public var isDozing: Bool {
        act == nil && state == .asleep
    }

    /// Lets the z's of a sleeping owl float up one step.
    public mutating func driftZs() {
        guard isDozing else { return }
        // After two, every z has taken the next one's place twice: the picture is the same again.
        drift = (drift + 1.0 / 3).truncatingRemainder(dividingBy: 2)
    }

    /// Plays something the owl does now and then in this state, unless it's busy.
    public mutating func fidget(at now: TimeInterval) {
        guard let gesture = OwlGesture.idle(in: state).randomElement() else { return }
        play(gesture, at: now)
    }

    /// Moves on to what comes after the current act, if its time is up.
    public mutating func advance(to now: TimeInterval) {
        while let current = act, let end, now >= end {
            switch current {
            case .activity:
                if !queue.isEmpty {
                    begin(.activity(queue.removeFirst()), at: now)
                } else if state == .asleep {
                    begin(.gesture(.cheer, base: OwlPose()), at: now)
                } else {
                    begin(.settle(from: pose(at: end)), at: now)
                }
            case let .gesture(_, base) where base != restingPose:
                begin(.settle(from: base), at: now)
            case .settle where state == .asleep:
                // Dozing off.
                begin(.gesture(.breathe, base: restingPose), at: now)
            case .gesture, .settle:
                act = nil
            }
        }
    }

    func pose(at now: TimeInterval) -> OwlPose {
        let elapsed = max(0, now - start)
        switch act {
        case nil: return restingPose
        case let .activity(activity): return OwlPose.at(elapsed, for: activity)
        case let .gesture(gesture, base): return gesture.pose(at: elapsed, on: base)
        case let .settle(old):
            let progress = min(elapsed / Self.settleDuration, 1)
            return old.blended(with: restingPose, amount: 1 - pow(1 - progress, 3))
        }
    }

    private mutating func begin(_ next: Act, at now: TimeInterval) {
        act = next
        start = now
        end = nil
        switch next {
        case .activity: updateEnd(at: now)
        case .settle: end = now + Self.settleDuration
        case let .gesture(gesture, _): end = now + gesture.duration
        }
    }

    /// An act repeats while its action runs. After that, or when another waits, it ends once it has
    /// told its story.
    private mutating func updateEnd(at now: TimeInterval) {
        guard let activity else { return }
        if running == activity, queue.isEmpty {
            end = nil
        } else if end == nil {
            end = start + activity.ending(after: now - start)
        }
    }
}

/// The owl drawn as its stage says, in the current foreground colour.
struct OwlStageView: View {
    let stage: OwlStage
    let height: CGFloat

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !stage.isMoving)) { context in
            OwlCanvas(
                pose: stage.pose(at: max(context.date, .now).timeIntervalSinceReferenceDate),
                height: height, commit: stage.showsError ? HootColor.danger : nil
            )
        }
    }
}

extension View {
    /// Moves `stage` on whenever its act ends.
    func advancing(_ stage: Binding<OwlStage>) -> some View {
        task(id: stage.wrappedValue) {
            guard let next = stage.wrappedValue.nextChange else { return }
            try? await Task.sleep(for: .seconds(max(0, next - Date.timeIntervalSinceReferenceDate)))
            guard !Task.isCancelled else { return }
            stage.wrappedValue.advance(to: Date.timeIntervalSinceReferenceDate)
        }
    }
}

/// The owl in the popover's header. It waves when the popover opens, acts out what runs, and does
/// something small when clicked. Under Reduce Motion it holds still.
public struct LiveOwl: View {
    let activity: OwlActivity?
    let openCount: Int
    let height: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var stage = OwlStage(.awake)

    public init(activity: OwlActivity?, openCount: Int, height: CGFloat) {
        self.activity = activity
        self.openCount = openCount
        self.height = height
    }

    public var body: some View {
        Group {
            if reduceMotion {
                OwlCanvas(pose: activity.map(OwlPose.still) ?? OwlState.awake.pose, height: height)
            } else {
                OwlStageView(stage: stage, height: height)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { stage.fidget(at: Date.timeIntervalSinceReferenceDate) }
        .onChange(of: openCount) { stage.play(.wave, at: Date.timeIntervalSinceReferenceDate) }
        .onChange(of: activity, initial: true) {
            stage.show(.awake, activity: activity, at: Date.timeIntervalSinceReferenceDate)
        }
        .advancing($stage)
    }
}
