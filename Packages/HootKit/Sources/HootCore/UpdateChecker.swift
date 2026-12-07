import Foundation
import Observation

/// A version number like "0.2.0" or "v1.4", compared part by part ("0.10" is newer than "0.9").
/// Anything after the numbers ("-beta.1") is ignored.
public struct AppVersion: Comparable, Sendable, CustomStringConvertible {
    public let parts: [Int]

    public init?(_ text: String) {
        var trimmed = Substring(text.trimmingCharacters(in: .whitespaces))
        if trimmed.first == "v" || trimmed.first == "V" {
            trimmed = trimmed.dropFirst()
        }
        let numbers = trimmed.prefix { $0.isNumber || $0 == "." }
        let parts = numbers.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !parts.isEmpty, !parts.contains(nil) else { return nil }
        self.parts = parts.compactMap(\.self)
    }

    public var description: String {
        parts.map(String.init).joined(separator: ".")
    }

    public static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        for index in 0 ..< max(lhs.parts.count, rhs.parts.count) {
            let (left, right) = (lhs.part(index), rhs.part(index))
            if left != right {
                return left < right
            }
        }
        return false
    }

    public static func == (lhs: AppVersion, rhs: AppVersion) -> Bool {
        !(lhs < rhs) && !(rhs < lhs)
    }

    private func part(_ index: Int) -> Int {
        index < parts.count ? parts[index] : 0
    }
}

/// The newest published release.
public struct LatestRelease: Equatable, Sendable {
    public var version: String
    /// The release's page, where it's downloaded.
    public var url: URL

    public init(version: String, url: URL) {
        self.version = version
        self.url = url
    }
}

/// Where Hoot's releases are published: GitHub Releases of the Hoot repository. Only the newest
/// non-draft, non-prerelease one counts. `nil` when nothing has been released yet.
public enum GitHubReleases {
    public static let repository = "YuLiangGoh/hoot"

    public static func latest() async throws -> LatestRelease? {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Hoot", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 {
            return nil
        }
        guard status == 200 else { throw URLError(.badServerResponse) }
        return try parse(data)
    }

    static func parse(_ data: Data) throws -> LatestRelease {
        struct Release: Decodable {
            let tag_name: String // swiftlint:disable:this identifier_name
            let html_url: URL // swiftlint:disable:this identifier_name
        }
        let release = try JSONDecoder().decode(Release.self, from: data)
        return LatestRelease(version: release.tag_name, url: release.html_url)
    }
}

/// Checks whether a newer Hoot has been released. Automatic checks run at most once a day; the
/// update itself is downloaded and installed by hand.
@MainActor
@Observable
public final class UpdateChecker {
    public enum Status: Equatable, Sendable {
        case idle
        case checking
        case upToDate
        case available(LatestRelease)
        /// The check couldn't reach GitHub (offline, rate-limited…).
        case failed
    }

    public private(set) var status: Status = .idle
    /// When the last check finished, successful or not. Kept between launches.
    public private(set) var lastChecked: Date?
    public let currentVersion: String

    @ObservationIgnored private let fetchLatest: @Sendable () async throws -> LatestRelease?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var automaticTask: Task<Void, Never>?

    public static let interval: TimeInterval = 24 * 60 * 60
    static let lastCheckedKey = "lastUpdateCheck"

    public init(
        currentVersion: String,
        defaults: UserDefaults = .standard,
        now: @escaping @Sendable () -> Date = { Date() },
        fetchLatest: @escaping @Sendable () async throws -> LatestRelease? = { try await GitHubReleases.latest() }
    ) {
        self.currentVersion = currentVersion
        self.defaults = defaults
        self.now = now
        self.fetchLatest = fetchLatest
        lastChecked = defaults.object(forKey: Self.lastCheckedKey) as? Date
    }

    /// The release to offer, if one is newer than this Hoot.
    public var availableUpdate: LatestRelease? {
        if case let .available(release) = status {
            return release
        }
        return nil
    }

    public func check() async {
        guard status != .checking else { return }
        status = .checking
        let result: Status
        do {
            if let latest = try await fetchLatest(),
               let latestVersion = AppVersion(latest.version),
               let current = AppVersion(currentVersion),
               latestVersion > current
            {
                result = .available(latest)
            } else {
                result = .upToDate
            }
        } catch {
            result = .failed
        }
        status = result
        lastChecked = now()
        defaults.set(lastChecked, forKey: Self.lastCheckedKey)
    }

    /// Whether a day has passed since the last check.
    public var isDue: Bool {
        guard let lastChecked else { return true }
        return now().timeIntervalSince(lastChecked) >= Self.interval
    }

    /// Checks now if a day has passed, then keeps checking once a day, until turned off.
    public func setAutomaticChecks(_ isOn: Bool) {
        automaticTask?.cancel()
        automaticTask = nil
        guard isOn else { return }
        automaticTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if isDue {
                    await check()
                }
                // Hourly, so a Mac that slept through the due time catches up soon after waking.
                try? await Task.sleep(for: .seconds(60 * 60))
            }
        }
    }
}
