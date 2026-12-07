import Foundation
@testable import HootCore
import XCTest

final class AppVersionTests: XCTestCase {
    func testComparesPartByPart() throws {
        func version(_ text: String) throws -> AppVersion {
            try XCTUnwrap(AppVersion(text), text)
        }
        XCTAssertLessThan(try version("0.9"), try version("0.10"))
        XCTAssertLessThan(try version("0.1.0"), try version("v0.2.0"))
        XCTAssertLessThan(try version("1.2"), try version("1.2.1"))
        XCTAssertEqual(try version("1.2"), try version("1.2.0"))
        XCTAssertEqual(try version("v1.4.0-beta.2").description, "1.4.0")
        XCTAssertNil(AppVersion("latest"))
        XCTAssertNil(AppVersion("1..2"))
    }

    func testReadsGitHubsLatestRelease() throws {
        let json = #"{"tag_name": "v0.2.0", "html_url": "https://github.com/YuLiangGoh/hoot/releases/tag/v0.2.0"}"#
        let release = try GitHubReleases.parse(Data(json.utf8))
        XCTAssertEqual(release.version, "v0.2.0")
        XCTAssertEqual(release.url.absoluteString, "https://github.com/YuLiangGoh/hoot/releases/tag/v0.2.0")
    }
}

@MainActor
final class UpdateCheckerTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "UpdateCheckerTests-\(UUID().uuidString)"
    private let release = LatestRelease(version: "v0.2.0", url: URL(string: "https://example.com/hoot/0.2.0")!)

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private func checker(
        _ version: String,
        now: Date = Date(timeIntervalSince1970: 1_000_000),
        latest: @escaping @Sendable () async throws -> LatestRelease?
    ) -> UpdateChecker {
        UpdateChecker(currentVersion: version, defaults: defaults, now: { now }, fetchLatest: latest)
    }

    func testOffersANewerRelease() async {
        let release = release
        let updates = checker("0.1.0") { release }
        await updates.check()
        XCTAssertEqual(updates.status, .available(release))
        XCTAssertEqual(updates.availableUpdate, release)
    }

    func testSameOrOlderReleaseIsUpToDate() async {
        let release = release
        let same = checker("0.2.0") { release }
        await same.check()
        XCTAssertEqual(same.status, .upToDate)
        XCTAssertNil(same.availableUpdate)

        let newer = checker("0.3.1") { release }
        await newer.check()
        XCTAssertEqual(newer.status, .upToDate)
    }

    func testNothingReleasedYetIsUpToDate() async {
        let updates = checker("0.1.0") { nil }
        await updates.check()
        XCTAssertEqual(updates.status, .upToDate)
    }

    func testOfflineFails() async {
        let updates = checker("0.1.0") { throw URLError(.notConnectedToInternet) }
        await updates.check()
        XCTAssertEqual(updates.status, .failed)
    }

    /// Automatic checks run once a day, counted from the last check, which survives a relaunch.
    func testDueOnceADay() async {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let first = checker("0.1.0", now: start) { nil }
        XCTAssertTrue(first.isDue, "never checked")
        await first.check()
        XCTAssertFalse(first.isDue)

        let relaunched = checker("0.1.0", now: start.addingTimeInterval(60 * 60)) { nil }
        XCTAssertEqual(relaunched.lastChecked, start)
        XCTAssertFalse(relaunched.isDue, "an hour later")
        let nextDay = checker("0.1.0", now: start.addingTimeInterval(UpdateChecker.interval)) { nil }
        XCTAssertTrue(nextDay.isDue, "a day later")
    }
}
