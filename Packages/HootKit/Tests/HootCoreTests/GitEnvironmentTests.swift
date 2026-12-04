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
}
