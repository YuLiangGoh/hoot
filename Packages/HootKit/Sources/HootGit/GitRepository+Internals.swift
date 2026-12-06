import Foundation

// Internals of `GitRepository`: running git, mapping failures, and helpers for the commands.

extension GitRepository {
    func restoreFromHead(_ path: String) async throws {
        try await git(
            ["--literal-pathspecs", "restore", "--source=HEAD", "--staged", "--worktree", "--", path],
            readOnly: false
        )
    }

    func trash(_ url: URL, using moveToTrash: (URL) throws -> Void) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            try moveToTrash(url)
        } catch {
            throw GitError(kind: .permissionDenied, command: ["discard"], output: error.localizedDescription)
        }
    }

    func defaultRemote() async throws -> String {
        let remotes = try await git(["remote"]).output.split(separator: "\n").map(String.init)
        if remotes.contains("origin") {
            return "origin"
        }
        if remotes.count == 1 {
            return remotes[0]
        }
        throw GitError(kind: remotes.isEmpty ? .noRemote : .noUpstream, command: ["push"])
    }

    func addingLineCounts(to changes: [FileChange], isInitial: Bool) async throws -> [FileChange] {
        // Compare against HEAD, or against the empty tree before the first commit.
        // (`hash-object --stdin` reads our empty stdin, giving the empty tree for SHA-1 and SHA-256 repos.)
        let base = isInitial ? try await git(["hash-object", "-t", "tree", "--stdin"]).output.trimmed : "HEAD"
        let numstat = try await git(["diff", "--numstat", "-z", base])
        let counts = Dictionary(
            NumstatParser.parse(numstat.stdout).map { ($0.path, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        return changes.map { change in
            var change = change
            if let entry = counts[change.path] {
                change.additions = entry.additions
                change.deletions = entry.deletions
                change.isBinary = entry.isBinary
            } else if change.kind == .untracked {
                let count = LineCounter.count(root.appendingPathComponent(change.path))
                change.additions = count.lines
                change.deletions = count.lines == nil ? nil : 0
                change.isBinary = count.isBinary
            }
            return change
        }
    }

    func operationInProgress() -> RepoOperation? {
        let fileManager = FileManager.default
        func exists(_ name: String) -> Bool {
            fileManager.fileExists(atPath: gitDirectory.appendingPathComponent(name).path)
        }
        if exists("rebase-merge") || exists("rebase-apply") {
            return .rebase
        }
        if exists("MERGE_HEAD") {
            return .merge
        }
        if exists("CHERRY_PICK_HEAD") {
            return .cherryPick
        }
        if exists("REVERT_HEAD") {
            return .revert
        }
        if exists("BISECT_LOG") {
            return .bisect
        }
        return nil
    }

    /// Most changed files whose modification time `lastActivity` reads. A repository with thousands
    /// of changes is recent enough to sort by its first few hundred.
    static let activityFileLimit = 200

    /// The newer of the last Git action and the most recently edited changed file.
    ///
    /// Git appends to `logs/HEAD` (the HEAD reflog) on every commit, checkout, pull, merge and
    /// reset, but not on fetch, so its modification time is the last thing done here without
    /// running another `git`. With the reflog turned off, the last commit's time stands in.
    func lastActivity(changes: [FileChange], isInitial: Bool) async -> Date? {
        var latest = Self.modificationDate(gitDirectory.appendingPathComponent("logs/HEAD"))
        if latest == nil, !isInitial,
           let log = try? await git(["log", "-1", "--format=%ct"], allowFailure: true), log.succeeded,
           let seconds = TimeInterval(log.output.trimmed)
        {
            latest = Date(timeIntervalSince1970: seconds)
        }
        for change in changes.prefix(Self.activityFileLimit) where change.kind != .deleted {
            guard let edited = Self.modificationDate(root.appendingPathComponent(change.path)) else { continue }
            latest = max(latest ?? edited, edited)
        }
        return latest
    }

    private static func modificationDate(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    func hookExists(_ name: String) -> Bool {
        // Honours the default hooks folder; a custom core.hooksPath falls back to "unknown".
        FileManager.default.isExecutableFile(atPath: gitDirectory.appendingPathComponent("hooks/\(name)").path)
    }

    /// Whether the repository (or the user's global config) sets its own ssh command,
    /// which `GIT_SSH_COMMAND` would otherwise override.
    func hasCustomSSHCommand() async -> Bool {
        let result = try? await runner.run(["config", "--get", "core.sshCommand"], in: root, timeout: Self.localTimeout)
        return result?.succeeded == true
    }

    @discardableResult
    func git(
        _ args: [String],
        readOnly: Bool = true,
        network: Bool = false,
        timeout: Duration? = nil,
        allowFailure: Bool = false
    ) async throws -> GitResult {
        guard FileManager.default.fileExists(atPath: root.path) else {
            throw GitError(kind: .pathMissing, command: args)
        }
        let setSSHCommand = await network ? !hasCustomSSHCommand() : true
        let timeout = timeout ?? (network ? Self.networkTimeout : Self.localTimeout)
        let result = try await Self.mapRunnerErrors(args) {
            try await runner.run(args, in: root, readOnly: readOnly, setSSHCommand: setSSHCommand, timeout: timeout)
        }
        if !result.succeeded, !allowFailure {
            throw error(for: args, result)
        }
        return result
    }

    func error(for args: [String], _ result: GitResult) -> GitError {
        // Some commands (commit, pull) report the reason on stdout.
        let output = [result.stderr, result.output].filter { !$0.isEmpty }.joined(separator: "\n")
        return GitError(
            kind: GitErrorClassifier.classify(output: output),
            command: args,
            exitCode: result.exitCode,
            output: output
        )
    }

    static func mapRunnerErrors(
        _ args: [String],
        _ body: () async throws -> GitResult
    ) async throws -> GitResult {
        do {
            return try await body()
        } catch let error as GitRunnerError {
            switch error {
            case .gitNotFound, .launchFailed:
                throw GitError(kind: .gitNotFound, command: args, output: String(describing: error))
            case let .timedOut(_, stderr):
                throw GitError(kind: .timedOut, command: args, output: stderr)
            case .cancelled:
                throw GitError(kind: .cancelled, command: args)
            }
        }
    }
}

/// Line counts for untracked files, which `git diff` doesn't cover.
enum LineCounter {
    static let maxBytes = 2 * 1024 * 1024

    /// - Returns: `lines == nil` for files too large to count or unreadable.
    static func count(_ url: URL) -> (lines: Int?, isBinary: Bool) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return (nil, false) }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maxBytes + 1) else { return (0, false) }
        // Same heuristic as git: a NUL byte in the first 8000 bytes means binary.
        if data.prefix(8000).contains(0) {
            return (nil, true)
        }
        if data.count > maxBytes {
            return (nil, false)
        }
        let newlines = data.reduce(0) { $1 == UInt8(ascii: "\n") ? $0 + 1 : $0 }
        let endsWithoutNewline = data.last.map { $0 != UInt8(ascii: "\n") } ?? false
        return (newlines + (endsWithoutNewline ? 1 : 0), false)
    }
}

extension String {
    var trimmed: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
