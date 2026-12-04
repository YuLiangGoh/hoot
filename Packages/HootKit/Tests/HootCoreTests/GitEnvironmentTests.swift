import Foundation
@testable import HootCore
import HootGit
import XCTest

final class GitEnvironmentTests: XCTestCase {
    func testDetectsInstalledGit() async {
        let environment = await GitEnvironment.detect()
        guard case let .available(path, version) = environment.status else {
            return XCTFail("Expected git to be available, got \(environment.status)")
        }
        XCTAssertTrue(version.hasPrefix("git version"))
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: path))
    }

    func testReportsLaunchFailure() async {
        let runner = GitRunner(executableURL: URL(fileURLWithPath: "/nonexistent/git"))
        let environment = await GitEnvironment.detect(using: runner)
        guard case .failed = environment.status else {
            return XCTFail("Expected failure, got \(environment.status)")
        }
    }

    func testMenuBarHostDefaultsToPanel() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "HootCoreTests-\(UUID().uuidString)"))
        XCTAssertEqual(MenuBarHostKind.current(defaults), .panel)
        defaults.set("extra", forKey: MenuBarHostKind.defaultsKey)
        XCTAssertEqual(MenuBarHostKind.current(defaults), .extra)
        defaults.set("bogus", forKey: MenuBarHostKind.defaultsKey)
        XCTAssertEqual(MenuBarHostKind.current(defaults), .panel)
    }
}
