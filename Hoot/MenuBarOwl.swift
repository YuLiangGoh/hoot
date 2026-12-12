import AppKit
import HootDesign

/// Draws the owl in the menu bar: what runs, then the state (see `OwlStage`), and something small now
/// and then while nothing happens. Under Reduce Motion nothing moves.
@MainActor
final class MenuBarOwl {
    private weak var button: NSStatusBarButton?
    private var stage: OwlStage?
    /// Redraws the owl, only while it moves.
    private var frames: Timer?
    private var frameRate: Double = 0
    /// Waits for the next idle movement, only while the owl holds still.
    private var idle: Timer?
    /// Moves the z's of a sleeping owl, one step at a time.
    private var doze: Timer?

    /// Seconds between idle movements. Each new image costs about 7 ms, because macOS redraws its copies
    /// of the menu bar item, so these are rare and have fewer frames than the acts.
    private static let idleDelay: ClosedRange<TimeInterval> = 40 ... 80

    /// Seconds between two steps of the z's, for the same reason.
    private static let dozeStep: TimeInterval = 2

    init(button: NSStatusBarButton?) {
        self.button = button
    }

    func show(_ state: OwlState, activity: OwlActivity?) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            stop()
            stage = nil
            button?.image = activity.map { OwlIcon.menuBarImage(stillFor: $0) } ?? OwlIcon.menuBarImage(state)
            return
        }
        var next = stage ?? OwlStage(state)
        next.show(state, activity: activity, at: now)
        // An unrelated change (the file count) changes nothing here.
        guard next != stage else { return }
        stage = next
        draw()
    }

    private var now: TimeInterval {
        ProcessInfo.processInfo.systemUptime
    }

    private func draw() {
        guard let stage else { return }
        button?.image = OwlIcon.menuBarImage(stage, at: now)
        updateDoze(stage.isDozing)
        if stage.isMoving {
            idle?.invalidate()
            idle = nil
            let rate: Double = stage.isFidgeting ? 12 : 30
            guard frames == nil || rate != frameRate else { return }
            frames?.invalidate()
            frameRate = rate
            frames = timer(every: 1 / rate, repeats: true) { owl in
                owl.stage?.advance(to: owl.now)
                owl.draw()
            }
        } else {
            frames?.invalidate()
            frames = nil
            guard idle == nil else { return }
            // The z's of a sleeping owl move already, so it does the rest half as often.
            let delay = Double.random(in: Self.idleDelay) * (stage.isDozing ? 2 : 1)
            idle = timer(every: delay, repeats: false) { $0.fidget() }
            idle?.tolerance = 5
        }
    }

    private func fidget() {
        idle = nil
        if mayMoveWhileIdle {
            stage?.fidget(at: now)
        }
        draw()
    }

    private func updateDoze(_ isDozing: Bool) {
        guard isDozing else {
            doze?.invalidate()
            doze = nil
            return
        }
        guard doze == nil else { return }
        doze = timer(every: Self.dozeStep, repeats: true) { owl in
            guard owl.mayMoveWhileIdle else { return }
            owl.stage?.driftZs()
            owl.draw()
        }
        doze?.tolerance = 0.3
    }

    /// Nobody's watching while the display sleeps or a full-screen app hides the menu bar.
    private var mayMoveWhileIdle: Bool {
        button?.window?.occlusionState.contains(.visible) == true
            && CGDisplayIsAsleep(CGMainDisplayID()) == 0
            && !ProcessInfo.processInfo.isLowPowerModeEnabled
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private func stop() {
        frames?.invalidate()
        frames = nil
        idle?.invalidate()
        idle = nil
        updateDoze(false)
    }

    private func timer(
        every interval: TimeInterval, repeats: Bool, _ body: @escaping @MainActor (MenuBarOwl) -> Void
    ) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: repeats) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self {
                    body(self)
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }
}
