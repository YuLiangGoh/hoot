#if DEBUG
    import AppKit
    import Darwin

    /// Debug builds only: `-HootPerfLog <file>` records how long the popover takes to open, and every
    /// second the app's memory footprint and the CPU time it has used, so `PerformanceUITests` can check
    /// the Phase 8 targets (open < 100 ms, idle CPU near 0 %, memory < 80 MB).
    ///
    /// Lines: `open <ms>` and `stats <seconds since launch> <footprint MB> <CPU seconds> <graphics MB>`.
    ///
    /// The footprint includes graphics memory. The first time the popover draws, the GPU driver holds
    /// about 110 MB of it for a second or two, then marks it reclaimable and it leaves the footprint;
    /// Hoot's own memory stays flat meanwhile. It's logged separately so the two can be told apart.
    @MainActor
    final class PerformanceProbe {
        static let shared: PerformanceProbe? = UserDefaults.standard.string(forKey: "HootPerfLog")
            .map { PerformanceProbe(path: $0) }

        private let file: URL
        private let start = Date()
        private var timer: Timer?

        private init(path: String) {
            file = URL(fileURLWithPath: path)
            try? Data().write(to: file)
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
                MainActor.assumeIsolated { PerformanceProbe.shared?.recordStats() }
            }
        }

        /// Call as the popover starts opening; the time is taken once it has drawn.
        func popoverWillOpen(_ panel: NSWindow) -> () -> Void {
            let began = Date()
            return { [weak self] in
                panel.displayIfNeeded()
                // The next turn of the run loop: AppKit has committed the frame to the screen.
                DispatchQueue.main.async {
                    self?.append("open \(String(format: "%.1f", Date().timeIntervalSince(began) * 1000))")
                }
            }
        }

        private func recordStats() {
            let seconds = String(format: "%.1f", Date().timeIntervalSince(start))
            let memory = Self.memory()
            let megabytes = String(format: "%.1f", Double(memory.footprint) / 1_048_576)
            let graphics = String(format: "%.1f", Double(memory.graphics) / 1_048_576)
            append("stats \(seconds) \(megabytes) \(String(format: "%.3f", Self.cpuSeconds())) \(graphics)")
        }

        private func append(_ line: String) {
            guard let handle = try? FileHandle(forWritingTo: file) else { return }
            handle.seekToEndOfFile()
            handle.write(Data((line + "\n").utf8))
            try? handle.close()
        }

        /// The physical footprint, as Activity Monitor's Memory column shows it, and the graphics
        /// memory counted in it.
        private static func memory() -> (footprint: UInt64, graphics: UInt64) {
            var info = task_vm_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
            let result = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
                }
            }
            guard result == KERN_SUCCESS else { return (0, 0) }
            return (info.phys_footprint, UInt64(max(0, info.ledger_tag_graphics_footprint)))
        }

        /// User plus system CPU time used so far, including the git processes Hoot ran.
        private static func cpuSeconds() -> Double {
            func seconds(_ who: Int32) -> Double {
                var usage = rusage()
                getrusage(who, &usage)
                return [usage.ru_utime, usage.ru_stime].reduce(0) {
                    $0 + Double($1.tv_sec) + Double($1.tv_usec) / 1_000_000
                }
            }
            return seconds(RUSAGE_SELF) + seconds(RUSAGE_CHILDREN)
        }
    }
#endif
