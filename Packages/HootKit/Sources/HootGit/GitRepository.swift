import Foundation

/// One local repository and the Git commands Hoot runs on it.
///
/// A plain value: it doesn't serialise commands. Phase 2 wraps each repository in an actor
/// so only one command runs on a repository at a time.
public struct GitRepository: Sendable {
    /// The working tree root (`git rev-parse --show-toplevel`).
    public let root: URL
    /// The `.git` directory, which may live elsewhere for worktrees and submodules.
    public let gitDirectory: URL
    public let runner: GitRunner

    /// Timeouts: local commands are quick; network commands may be slow on big repos.
    public static let localTimeout: Duration = .seconds(15)
    public static let networkTimeout: Duration = .seconds(120)

    public init(root: URL, gitDirectory: URL, runner: GitRunner) {
        self.root = root
        self.gitDirectory = gitDirectory
        self.runner = runner
    }

    /// Opens the repository containing `url`, which may be any folder inside the working tree.
    public static func open(at url: URL, runner: GitRunner) async throws -> GitRepository {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw GitError(kind: .pathMissing, command: ["rev-parse"])
        }
        let args = ["rev-parse", "--show-toplevel", "--absolute-git-dir"]
        let result = try await mapRunnerErrors(args) {
            try await runner.run(args, in: url, timeout: localTimeout)
        }
        let lines = result.output.split(separator: "\n").map(String.init)
        guard result.succeeded, lines.count == 2 else {
            throw GitError(kind: .notARepository, command: args, exitCode: result.exitCode, output: result.stderr)
        }
        return GitRepository(
            root: URL(fileURLWithPath: lines[0], isDirectory: true),
            gitDirectory: URL(fileURLWithPath: lines[1], isDirectory: true),
            runner: runner
        )
    }

    // MARK: - Reading state

    /// Branch, tracking and changed files with line counts.
    public func status() async throws -> RepoStatus {
        let result = try await git(["status", "--porcelain=v2", "--branch", "-z", "--untracked-files=all"])
        let (branch, parsedChanges) = StatusParser.parse(result.stdout)
        // Conflicted files first: they're what needs doing before anything else (Phase 22).
        var changes = parsedChanges.filter { $0.kind == .conflicted } + parsedChanges.filter { $0.kind != .conflicted }
        if !changes.isEmpty {
            changes = try await addingLineCounts(to: changes, isInitial: branch.isInitial)
        }
        return await RepoStatus(
            branch: branch,
            changes: changes,
            operationInProgress: operationInProgress(),
            lastActivity: lastActivity(changes: changes, isInitial: branch.isInitial)
        )
    }

    /// The last `limit` commits on the current branch, marking those no remote has yet.
    ///
    /// Each commit carries its parents, and the order is topological (children before parents), so
    /// the History tab can lay out the lane graph. The upstream's side of a diverged branch comes
    /// from `incoming(limit:)`, which uses the same format and order.
    public func history(limit: Int = 20) async throws -> RepoHistory {
        let log = try await git(
            ["log", "-n", String(limit), "--topo-order", "--format=\(LogParser.format)"],
            allowFailure: true
        )
        guard log.succeeded else {
            // A repository without commits has no history; anything else is a real error.
            if log.stderr.contains("does not have any commits yet") {
                return RepoHistory(commits: [])
            }
            throw error(for: ["log"], log)
        }
        var commits = LogParser.parse(log.output)

        let upstreamName = try await git(["rev-parse", "--abbrev-ref", "@{upstream}"], allowFailure: true)
        let upstream = upstreamName.succeeded ? upstreamName.output.trimmed : nil
        var upstreamCommit: String?
        let unpushedArgs: [String]
        if upstream != nil {
            upstreamCommit = try await git(["rev-parse", "@{upstream}"]).output.trimmed
            unpushedArgs = ["rev-list", "-n", String(limit), "@{upstream}..HEAD"]
        } else {
            // No upstream: anything not on any remote is unpushed.
            unpushedArgs = ["rev-list", "-n", String(limit), "HEAD", "--not", "--remotes"]
        }
        let unpushed = try await Set(git(unpushedArgs).output.split(separator: "\n").map(String.init))
        for index in commits.indices {
            commits[index].isPushed = !unpushed.contains(commits[index].hash)
        }
        return RepoHistory(commits: commits, upstream: upstream, upstreamCommit: upstreamCommit)
    }

    // MARK: - Actions

    /// Commits exactly `paths`, leaving every other change (even already-staged ones) uncommitted.
    ///
    /// Hoot has no staging step: the checkboxes choose what goes into the next commit.
    /// While a merge, cherry-pick or revert is unfinished, Git only allows committing everything, which
    /// finishes it; `paths` must then cover every change. A rebase is finished in the editor or Terminal.
    /// - Returns: The new commit's hash.
    @discardableResult
    public func commit(message: String, paths: [String]) async throws -> String {
        guard !message.trimmed.isEmpty else { throw GitError(kind: .emptyMessage, command: ["commit"]) }
        let operation = operationInProgress()
        // A merge whose conflicts were all resolved to the current branch's side changes no file, but
        // still needs its commit. Cherry-picks and reverts that change nothing have nothing to commit.
        guard !paths.isEmpty || operation == .merge else { throw GitError(kind: .nothingToCommit, command: ["commit"]) }
        switch operation {
        case .rebase:
            throw GitError(kind: .operationInProgress(.rebase), command: ["commit"])
        case let operation? where operation != .bisect:
            return try await commitAll(message: message, paths: paths, finishing: operation)
        default:
            break
        }

        // `commit --only` takes each path's working-tree state, including deletions, but only for
        // paths git already knows. So first add the paths that exist on disk (new files). Paths that
        // are gone (deleted files, the old side of a rename) must not be passed to `add`: if they're
        // already out of the index, `add` fails with "did not match any files".
        // `--literal-pathspecs`: paths are file names, never patterns like `:(glob)*`.
        let onDisk = paths.filter { path in
            (try? FileManager.default.attributesOfItem(atPath: root.appendingPathComponent(path).path)) != nil
        }
        if !onDisk.isEmpty {
            try await git(["--literal-pathspecs", "add", "--all", "--"] + onDisk, readOnly: false)
        }
        return try await runCommit(["--literal-pathspecs", "commit", "--only", "--message", message, "--"] + paths)
    }

    /// Commits every change, finishing a merge, cherry-pick or revert. Refuses if `paths` leaves any out,
    /// so nothing is committed that wasn't chosen.
    private func commitAll(message: String, paths: [String], finishing operation: RepoOperation) async throws -> String {
        let result = try await git(["status", "--porcelain=v2", "-z", "--untracked-files=all"])
        let changed = Set(StatusParser.parse(result.stdout).changes.flatMap(\.allPaths))
        guard changed.isSubset(of: Set(paths)) else {
            throw GitError(kind: .operationInProgress(operation), command: ["commit"])
        }
        try await git(["add", "--all"], readOnly: false)
        return try await runCommit(["commit", "--message", message])
    }

    private func runCommit(_ args: [String]) async throws -> String {
        let result = try await git(args, readOnly: false, timeout: Self.networkTimeout, allowFailure: true)
        guard result.succeeded else {
            var failure = error(for: args, result)
            if failure.kind == .unknown, hookExists("pre-commit") || hookExists("commit-msg") {
                failure = GitError(kind: .hookFailed, command: args, exitCode: result.exitCode, output: failure.output)
            }
            throw failure
        }
        return try await git(["rev-parse", "HEAD"]).output.trimmed
    }

    /// Pushes the current branch. Without an upstream, pushes to `origin` (or the only remote)
    /// and sets it as upstream.
    public func push() async throws {
        let branch = try await status().branch
        if branch.isDetached {
            throw GitError(kind: .noUpstream, command: ["push"])
        }
        if branch.hasUpstream {
            try await git(["push"], readOnly: false, network: true)
        } else {
            let remote = try await defaultRemote()
            try await git(["push", "--set-upstream", remote, "HEAD"], readOnly: false, network: true)
        }
    }

    /// Fetches and integrates the upstream using the user's own `pull` settings (merge, rebase, ff-only).
    public func pull() async throws {
        guard try await status().branch.hasUpstream else { throw GitError(kind: .noUpstream, command: ["pull"]) }
        let args = ["pull"]
        let result = try await git(args, readOnly: false, network: true, allowFailure: true)
        guard result.succeeded else {
            let failure = error(for: args, result)
            // Whatever git said, unresolved files mean the pull stopped on conflicts.
            let changesAfterPull = await (try? status())?.changes ?? []
            let conflicted = changesAfterPull.filter { $0.kind == .conflicted }.map(\.path)
            if !conflicted.isEmpty || failure.kind == .mergeConflict(paths: []) {
                throw GitError(
                    kind: .mergeConflict(paths: conflicted),
                    command: args,
                    exitCode: result.exitCode,
                    output: failure.output
                )
            }
            throw failure
        }
    }

    /// Updates remote-tracking branches without touching the working tree.
    public func fetch() async throws {
        try await git(["fetch", "--prune"], readOnly: false, network: true)
    }

    /// Throws away local changes. Files that only exist locally (untracked or newly added)
    /// go to the Trash so they can be recovered; tracked files are restored from `HEAD`.
    ///
    /// - Parameter moveToTrash: Injected for tests. Defaults to the Finder Trash.
    public func discard(
        _ changes: [FileChange],
        moveToTrash: @Sendable (URL) throws -> Void = GitRepository.moveToTrash
    ) async throws {
        for change in changes {
            let file = root.appendingPathComponent(change.path)
            switch change.kind {
            case .untracked:
                try trash(file, using: moveToTrash)
            case .added:
                try await git(["--literal-pathspecs", "rm", "--cached", "--force", "--quiet", "--", change.path], readOnly: false)
                try trash(file, using: moveToTrash)
            case .renamed:
                try await git(["--literal-pathspecs", "rm", "--cached", "--force", "--quiet", "--", change.path], readOnly: false)
                try trash(file, using: moveToTrash)
                if let original = change.originalPath {
                    try await restoreFromHead(original)
                }
            case .modified, .deleted, .conflicted:
                try await restoreFromHead(change.path)
            }
        }
    }

    public static func moveToTrash(_ url: URL) throws {
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }
}
