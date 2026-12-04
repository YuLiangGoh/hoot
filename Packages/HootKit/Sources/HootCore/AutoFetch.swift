import Foundation
import Network

/// How often Hoot fetches in the background (Settings → Auto-fetch).
public enum AutoFetchInterval: Int, Codable, Sendable, CaseIterable {
    case off = 0
    case fiveMinutes = 5
    case fifteenMinutes = 15
    case thirtyMinutes = 30

    public var seconds: TimeInterval? {
        self == .off ? nil : TimeInterval(rawValue * 60)
    }
}

/// Decides which repositories are due for a background fetch.
///
/// Repositories never fetched since launch are spread over the first `firstRoundWindow`, so
/// launching with 30 repositories doesn't start 30 network operations at once. After that each
/// repository is due `interval` after its own last fetch, which keeps them staggered.
public enum AutoFetchPlanner {
    public static let firstRoundWindow: TimeInterval = 120

    public static func due(
        _ ids: [UUID],
        lastFetched: [UUID: Date],
        startedAt: Date,
        now: Date,
        interval: TimeInterval
    ) -> [UUID] {
        let window = min(interval, firstRoundWindow)
        return ids.enumerated().compactMap { index, id in
            let dueAt = lastFetched[id].map { $0.addingTimeInterval(interval) }
                ?? startedAt.addingTimeInterval(window * Double(index) / Double(max(ids.count, 1)))
            return now >= dueAt ? id : nil
        }
    }
}

/// Whether background fetches should run right now.
public protocol FetchConditions: Sendable {
    var allowsBackgroundFetch: Bool { get }
}

/// Skips background fetches while offline or in Low Power Mode. Manual fetches always run.
public final class SystemFetchConditions: FetchConditions, @unchecked Sendable {
    // @unchecked: `isOnline` is guarded by `lock`.
    private let monitor = NWPathMonitor()
    private let lock = NSLock()
    private var isOnline = true

    public init() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            lock.withLock { self.isOnline = path.status == .satisfied }
        }
        monitor.start(queue: DispatchQueue(label: "io.github.yulianggoh.hoot.network"))
    }

    deinit {
        monitor.cancel()
    }

    public var allowsBackgroundFetch: Bool {
        let online = lock.withLock { isOnline }
        return online && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }
}
