import Foundation
import HootGit
import XCTest

/// Builds throwaway repositories for tests: local repos, bare "remotes" and clones.
///
/// Git runs with an isolated config (no system config, a fixture global config), so the developer's
/// own settings (hooks, signing, pull mode, default branch) can't change test results.
public final class GitFixture: Sendable {
    public let base: URL
    public let runner: GitRunner

    public init() throws {
        base = FileManager.default.temporaryDirectory
            .appendingPathComponent("HootGitFixture-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)

        let globalConfig = base.appendingPathComponent("gitconfig")
        try """
        [user]
            name = Hoot Test
            email = test@hoot.invalid
        [init]
            defaultBranch = main
        [commit]
            gpgsign = false
        [advice]
            detachedHead = false
        """.write(to: globalConfig, atomically: true, encoding: .utf8)

        let gitURL = try XCTUnwrap(GitLocator.locate(), "git must be installed")
        var env = ProcessInfo.processInfo.environment
        env["GIT_CONFIG_GLOBAL"] = globalConfig.path
        env["GIT_CONFIG_NOSYSTEM"] = "1"
        env.removeValue(forKey: "GIT_SSH_COMMAND")
        runner = GitRunner(executableURL: gitURL, baseEnvironment: env)
    }

    deinit {
        try? FileManager.default.removeItem(at: base)
    }

    public func url(_ name: String) -> URL {
        base.appendingPathComponent(name, isDirectory: true)
    }

    /// A new repository with one commit containing README.md.
    public func makeRepo(_ name: String = "repo", initialCommit: Bool = true) async throws -> URL {
        let dir = url(name)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try await git(["init", "-q"], in: dir)
        if initialCommit {
            try write("# \(name)\n", to: "README.md", in: dir)
            try await commitAll("Initial commit", in: dir)
        }
        return dir
    }

    /// A bare remote seeded from a new repo, plus a clone of it that tracks origin/main.
    public func makeRemoteAndClone(_ name: String = "clone") async throws -> (remote: URL, clone: URL) {
        let seed = try await makeRepo("\(name)-seed")
        let remote = url("\(name)-remote.git")
        try await git(["clone", "-q", "--bare", seed.path, remote.path], in: base)
        let clone = url(name)
        try await git(["clone", "-q", remote.path, clone.path], in: base)
        return (remote, clone)
    }

    /// Another clone of the same remote, standing in for a teammate who pushes.
    public func makeTeammate(of remote: URL, name: String = "teammate") async throws -> URL {
        let dir = url(name)
        try await git(["clone", "-q", remote.path, dir.path], in: base)
        return dir
    }

    public func open(_ dir: URL) async throws -> GitRepository {
        try await GitRepository.open(at: dir, runner: runner)
    }

    public func write(_ content: String, to path: String, in repo: URL) throws {
        let file = repo.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: file, atomically: true, encoding: .utf8)
    }

    public func read(_ path: String, in repo: URL) throws -> String {
        try String(contentsOf: repo.appendingPathComponent(path), encoding: .utf8)
    }

    public func exists(_ path: String, in repo: URL) -> Bool {
        FileManager.default.fileExists(atPath: repo.appendingPathComponent(path).path)
    }

    public func commitAll(_ message: String, in repo: URL) async throws {
        try await git(["add", "-A"], in: repo)
        try await git(["commit", "-q", "-m", message], in: repo)
    }

    /// Runs git directly (not through GitRepository) to set up state. Fails the test on error.
    @discardableResult
    public func git(_ args: [String], in dir: URL) async throws -> String {
        let result = try await runner.run(args, in: dir, readOnly: false, timeout: .seconds(30))
        guard result.succeeded else {
            throw FixtureError(message: "git \(args.joined(separator: " ")) failed: \(result.stderr)")
        }
        return result.output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public struct FixtureError: Error, CustomStringConvertible {
        let message: String
        public var description: String {
            message
        }
    }
}

/// Asserts that `body` throws a `GitError` of the given kind.
/// Runs on the caller's actor (`isolation`), so a `@MainActor` test can pass closures that touch its state.
public func assertGitError(
    _ expected: GitError.Kind,
    isolation _: isolated (any Actor)? = #isolation,
    file: StaticString = #filePath,
    line: UInt = #line,
    _ body: () async throws -> some Any
) async {
    do {
        _ = try await body()
        XCTFail("Expected GitError \(expected), but nothing was thrown", file: file, line: line)
    } catch let error as GitError {
        XCTAssertEqual(error.kind, expected, "output: \(error.output)", file: file, line: line)
    } catch {
        XCTFail("Expected GitError \(expected), got \(error)", file: file, line: line)
    }
}
