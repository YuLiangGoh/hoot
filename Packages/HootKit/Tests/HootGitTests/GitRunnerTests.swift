import Foundation
@testable import HootGit
import XCTest

final class GitRunnerTests: XCTestCase {
    // XCTest creates a fresh instance per test, so each test gets its own temp directory.
    private let runner = GitRunner(executableURL: GitLocator.locate() ?? URL(fileURLWithPath: "/usr/bin/git"))
    private let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("HootGitTests-\(UUID().uuidString)", isDirectory: true)

    override func setUpWithError() throws {
        try XCTSkipIf(GitLocator.locate() == nil, "git must be installed to run these tests")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testVersionSucceeds() async throws {
        let result = try await runner.run(["--version"])
        XCTAssertTrue(result.succeeded)
        XCTAssertTrue(result.output.hasPrefix("git version"), result.output)
    }

    func testRunsInWorkingDirectory() async throws {
        _ = try await runner.run(["init", "-q", "-b", "main"], in: tempDir, readOnly: false)
        let result = try await runner.run(["rev-parse", "--is-inside-work-tree"], in: tempDir)
        XCTAssertEqual(result.output.trimmingCharacters(in: .whitespacesAndNewlines), "true")
    }

    func testFailureReportsExitCodeAndStderr() async throws {
        let result = try await runner.run(["rev-parse", "--show-toplevel"], in: tempDir)
        XCTAssertFalse(result.succeeded)
        XCTAssertTrue(result.stderr.contains("not a git repository"), result.stderr)
    }

    func testEnvironmentNeverPrompts() {
        let env = runner.environment(readOnly: true)
        XCTAssertEqual(env["GIT_TERMINAL_PROMPT"], "0")
        XCTAssertEqual(env["LC_ALL"], "C")
        XCTAssertEqual(env["GIT_OPTIONAL_LOCKS"], "0")
        XCTAssertTrue(env["GIT_SSH_COMMAND"]?.contains("BatchMode=yes") ?? false)
        XCTAssertNil(runner.environment(readOnly: false)["GIT_OPTIONAL_LOCKS"])
    }

    func testKeepsUserSSHCommand() {
        let custom = GitRunner(executableURL: runner.executableURL, baseEnvironment: ["GIT_SSH_COMMAND": "ssh -i key"])
        XCTAssertEqual(custom.environment(readOnly: true)["GIT_SSH_COMMAND"], "ssh -i key")
    }

    func testTimeoutTerminatesGit() async throws {
        let start = ContinuousClock.now
        do {
            _ = try await runner.run(["-c", "alias.hang=!sleep 5", "hang"], in: tempDir, timeout: .milliseconds(300))
            XCTFail("Expected a timeout")
        } catch let GitRunnerError.timedOut(after, _) {
            XCTAssertEqual(after, .milliseconds(300))
        }
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(3))
    }

    func testTimeoutAlsoKillsChildrenHoldingThePipes() async throws {
        // Like `git fetch` running `sh -c ssh …`: the grandchild inherits stdout/stderr.
        let start = ContinuousClock.now
        do {
            _ = try await runner.run(
                ["-c", "alias.hang=!sh -c 'sleep 30 & sleep 30; wait'", "hang"],
                in: tempDir,
                timeout: .milliseconds(300)
            )
            XCTFail("Expected a timeout")
        } catch GitRunnerError.timedOut {}
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(3), "returned without waiting for the children")
    }

    /// Git exits, but a child it left in the background (like auto-maintenance after a commit) still
    /// holds stdout and stderr: the result comes back with what git wrote, not when the child ends.
    func testReturnsWhenGitExitsWhileABackgroundChildHoldsThePipes() async throws {
        let start = ContinuousClock.now
        let result = try await runner.run(
            ["-c", "alias.leave=!echo done; sleep 30 &", "leave"],
            in: tempDir,
            timeout: .seconds(20)
        )
        XCTAssertEqual(result.exitCode, 0)
        XCTAssertEqual(String(decoding: result.stdout, as: UTF8.self), "done\n")
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(6), "didn't wait for the background child")
    }

    func testCancellationTerminatesGit() async throws {
        let runner = runner
        let dir = tempDir
        let task = Task {
            try await runner.run(["-c", "alias.hang=!sleep 5", "hang"], in: dir, timeout: .seconds(30))
        }
        try await Task.sleep(for: .milliseconds(200))
        let start = ContinuousClock.now
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch let error as GitRunnerError {
            XCTAssertEqual(error, .cancelled)
        }
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(3))
    }
}

final class GitLocatorTests: XCTestCase {
    func testPreferredPathWins() {
        let url = GitLocator.locate(preferredPath: "/custom/git", candidates: ["/usr/bin/git"]) { _ in true }
        XCTAssertEqual(url?.path, "/custom/git")
    }

    func testFallsBackInOrder() {
        let url = GitLocator.locate(candidates: ["/a/git", "/b/git", "/c/git"]) { $0 != "/a/git" }
        XCTAssertEqual(url?.path, "/b/git")
    }

    func testReturnsNilWhenNothingUsable() {
        XCTAssertNil(GitLocator.locate(candidates: ["/a/git"]) { _ in false })
    }
}
