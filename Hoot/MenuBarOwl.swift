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

    /// Seconds between idle movements. Each new image costs about 7 ms, because macOS redraws its copies
    /// of the menu bar item, so these are rare and have fewer frames than the acts.
    private static let idleDelay: ClosedRange<TimeInterval> = 40 ... 80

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
        if stage.isMoving {
            idle?.invalidate()
            idle = nil
            let rate: Double = stage.isFidgeting ? 12 : 20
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
            idle = timer(every: .random(in: Self.idleDelay), repeats: false) { $0.fidget() }
            idle?.tolerance = 5
        }
    }

    private func fidget() {
        idle = nil
        let isWatched = CGDisplayIsAsleep(CGMainDisplayID()) == 0
        if isWatched, !ProcessInfo.processInfo.isLowPowerModeEnabled,
           !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        {
            stage?.fidget(at: now)
        }
        draw()
    }

    private func stop() {
        frames?.invalidate()
        frames = nil
        idle?.invalidate()
        idle = nil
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
