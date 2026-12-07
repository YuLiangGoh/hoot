import XCTest

/// Phase 8's performance targets, measured on the stress scenario: 50 repositories, one with 5,000
/// changed files and a monorepo of 20,000 tracked files. Debug builds write what they measure to
/// `-HootPerfLog` (see `PerformanceProbe`); these tests read it back.
///
/// Targets: the popover opens in under 100 ms, Hoot uses about 0 % CPU when idle, and under 80 MB.
/// Memory leaves out graphics memory: the first time the popover draws, the GPU driver holds about
/// 110 MB for a second or two before marking it reclaimable. It's still reported.
@MainActor
final class PerformanceUITests: XCTestCase {
    private var app = XCUIApplication()
    private var log = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("hoot-perf-\(UUID().uuidString).log")

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        app.terminate()
        try? FileManager.default.removeItem(at: log)
    }

    func testStressScenarioMeetsTargets() throws {
        // Background fetches are off so the idle window is idle: with them on, the first round
        // fetches all 50 repositories over two minutes, about 1 CPU-second every 30 seconds.
        app.launchArguments = [
            "-HootDemo", "stress", "-HootPerfLog", log.path, "-HootOpenPopoverOnLaunch",
            "-HootDefaultsSuite", "io.github.yulianggoh.hoot.uitests.perf", "-autoFetchMinutes", "0",
        ]
        app.launch()
        let popover = app.dialogs["hoot-popover"]
        XCTAssertTrue(row("generated-assets").waitForExistence(timeout: 60), "the 50 repositories are built")
        waitForLabel(row("generated-assets"), containing: "5000 changed files")
        waitForLabel(element("footer"), containing: "50 repositories")

        // A list capped at 200 files, then "and 4800 more files". The rows are built as they scroll
        // into view, so scroll down to the end of the list, then back.
        expand("generated-assets")
        let more = app.staticTexts["and 4800 more files"]
        let list = app.scrollViews.firstMatch
        for _ in 0 ..< 12 where !more.exists {
            list.scroll(byDeltaX: 0, deltaY: -600)
        }
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        attach("generated-assets")
        list.scroll(byDeltaX: 0, deltaY: 10000)
        tap(row("generated-assets"))

        // The monorepo opens straight away despite its 20,000 files. (The list only builds the
        // rows on screen, so find it by name.)
        tap(element("search-field"))
        element("search-field").typeText("monorepo")
        waitForLabel(row("monorepo"), containing: "in sync")
        expand("monorepo")
        XCTAssertTrue(app.buttons["History"].waitForExistence(timeout: 3))
        attach("monorepo")
        tap(row("monorepo"))
        tap(element("search-field"))
        element("search-field").typeKey("a", modifierFlags: .command)
        element("search-field").typeKey(.delete, modifierFlags: [])

        // Opening the popover, five times.
        for _ in 0 ..< 5 {
            close(popover)
            reopen()
            XCTAssertTrue(popover.waitForExistence(timeout: 3))
            waitUntilStill(row("generated-assets"))
        }

        // Idle: nothing changes for 15 seconds.
        close(popover)
        let idleStart = try lastStats()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 15))
        let idleEnd = try lastStats()

        let opens = try lines("open").compactMap { Double($0[1]) }
        let stats = try lines("stats")
        let footprints = stats.compactMap { fields in Double(fields[2]).map { $0 - graphics(fields) } }
        let graphicsPeak = stats.map(graphics).max() ?? 0
        let idleCPU = (idleEnd.cpu - idleStart.cpu) / (idleEnd.seconds - idleStart.seconds) * 100
        let report = """
        opens (ms): \(opens.map { String(format: "%.1f", $0) }.joined(separator: ", "))
        peak memory: \(String(format: "%.1f", footprints.max() ?? 0)) MB, now \(String(format: "%.1f", idleEnd.megabytes)) MB
        peak graphics memory (not counted): \(String(format: "%.1f", graphicsPeak)) MB
        idle CPU: \(String(format: "%.2f", idleCPU)) % over \(Int(idleEnd.seconds - idleStart.seconds)) s
        """
        add(XCTAttachment(string: report))
        print(report)

        // The first open includes launching; the rest are what a person sees every day.
        let reopens = opens.dropFirst()
        XCTAssertEqual(reopens.count, 5, report)
        XCTAssertLessThan(reopens.sorted()[reopens.count / 2], 100, "median popover open, ms\n\(report)")
        XCTAssertLessThan(footprints.max() ?? .infinity, 80, "peak memory, MB\n\(report)")
        XCTAssertLessThan(idleCPU, 1, "idle CPU, %\n\(report)")
    }

    // MARK: - Helpers

    /// Esc until the popover closes: the first leaves the search field, which has focus when it opens.
    private func close(_ popover: XCUIElement) {
        for _ in 0 ..< 3 where popover.exists {
            app.typeKey(.escape, modifierFlags: [])
            _ = popover.waitForNonExistence(timeout: 1)
        }
        XCTAssertFalse(popover.exists, "the popover closes")
    }

    /// Opens the popover from the menu bar icon, or with the global shortcut when macOS hides the
    /// icon (no room beside the notch).
    private func reopen() {
        let statusItem = app.statusItems.firstMatch
        if statusItem.exists, statusItem.isHittable {
            statusItem.click()
        } else {
            XCUIApplication(bundleIdentifier: "com.apple.finder").typeKey("g", modifierFlags: [.option, .command])
        }
    }

    private func lines(_ kind: String) throws -> [[Substring]] {
        try String(contentsOf: log, encoding: .utf8)
            .split(separator: "\n")
            .map { $0.split(separator: " ") }
            .filter { $0.first.map(String.init) == kind }
    }

    private func lastStats() throws -> (seconds: Double, megabytes: Double, cpu: Double) {
        let fields = try XCTUnwrap(lines("stats").last)
        return try (
            XCTUnwrap(Double(fields[1])), XCTUnwrap(Double(fields[2])) - graphics(fields), XCTUnwrap(Double(fields[3]))
        )
    }

    /// The graphics memory in a `stats` line, in MB (0 for logs from before it was recorded).
    private func graphics(_ fields: [Substring]) -> Double {
        fields.count > 4 ? Double(fields[4]) ?? 0 : 0
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func row(_ name: String) -> XCUIElement {
        element("repo-row-\(name)")
    }

    private func expand(_ name: String) {
        XCTAssertTrue(row(name).waitForExistence(timeout: 20), name)
        waitUntilStill(row(name))
        tap(row(name))
        waitUntilStill(row(name))
    }

    private func waitUntilStill(_ element: XCUIElement) {
        var frame = element.frame
        var stillFor = 0
        for _ in 0 ..< 40 where stillFor < 3 {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
            let now = element.frame
            stillFor = now == frame ? stillFor + 1 : 0
            frame = now
        }
    }

    private func tap(_ element: XCUIElement) {
        element.hover()
        element.click()
    }

    private func waitForLabel(_ element: XCUIElement, containing value: String, timeout: TimeInterval = 60) {
        let predicate = NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", value, value)
        let found = XCTNSPredicateExpectation(predicate: predicate, object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [found], timeout: timeout), .completed, "\(value) in: \(element.label)")
    }

    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.dialogs["hoot-popover"].screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
