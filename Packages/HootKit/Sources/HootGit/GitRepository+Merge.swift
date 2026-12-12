import Foundation

// MARK: - Merging (Phase 22)

public extension GitRepository {
    /// Merging is refused during another unfinished operation (bisect aside), as Git refuses it.
    private func ensureNoOperation(_ command: [String]) throws {
        if let operation = operationInProgress(), operation != .bisect {
            throw GitError(kind: .operationInProgress(operation), command: command)
        }
    }

    /// What merging `source` into the current branch would bring in, with up to `limit` incoming commits.
    func mergePreview(_ source: MergeSource, limit: Int = 20) async throws -> MergePreview {
        let countArgs = ["rev-list", "--left-right", "--count", "HEAD...\(source.ref)"]
        let counts = try await git(countArgs).output.split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
        guard counts.count == 2 else { throw GitError(kind: .unknown, command: countArgs) }
        let incoming = try await LogParser.parse(git([
            "log", "-n", String(limit), "--topo-order", "--format=\(LogParser.format)", "HEAD..\(source.ref)",
        ]).output)
        let head = try await git(["symbolic-ref", "--quiet", "--short", "HEAD"], allowFailure: true)
        let currentBranch = head.succeeded ? head.output.trimmed : nil
        let mergeFF = try await git(["config", "--get", "merge.ff"], allowFailure: true)
        return try await MergePreview(
            source: source,
            currentBranch: currentBranch,
            incoming: incoming,
            incomingCount: counts[1],
            currentOnlyCount: counts[0],
            configuredMode: MergeMode(mergeFF: mergeFF.succeeded ? mergeFF.output.trimmed : nil),
            defaultMessage: defaultMergeMessage(source, into: currentBranch)
        )
    }

    /// Git's own merge message: "Merge branch 'x'" or "Merge remote-tracking branch 'origin/x'", with
    /// " into y" unless `y` matches `merge.suppressDest` (by default `master`).
    func defaultMergeMessage(_ source: MergeSource, into current: String?) async throws -> String {
        let what = source.isRemote ? "remote-tracking branch" : "branch"
        var message = "Merge \(what) '\(source.name)'"
        guard let current else { return message }
        let configured = try await git(["config", "--get-all", "merge.suppressDest"], allowFailure: true)
        var patterns = ["master"]
        if configured.succeeded {
            // An empty value clears the ones before it.
            patterns = []
            var values = configured.output.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            if values.last == "" {
                values.removeLast()
            }
            for value in values {
                if value.isEmpty {
                    patterns = []
                } else {
                    patterns.append(value)
                }
            }
        }
        if !patterns.contains(where: { fnmatch($0, current, 0) == 0 }) {
            message += " into \(current)"
        }
        return message
    }

    /// Merges `source` into the current branch: `git merge --no-edit [--ff|--no-ff|--ff-only] -m <message>`.
    /// Hooks run as they would in Terminal. Never pushes.
    ///
    /// - Parameter stashingChanges: Stash uncommitted changes first and put them back after
    ///   ("Stash and Merge"). If the merge stops on conflicts they stay in the stash.
    /// - Throws: `.mergeConflict` when it stops on conflicts (the merge is then in progress),
    ///   `.localChangesWouldBeOverwritten` when uncommitted changes are in the way, `.notFastForward`
    ///   when `.fastForwardOnly` can't.
    @discardableResult
    func merge(
        _ source: MergeSource,
        mode: MergeMode,
        message: String,
        stashingChanges: Bool = false
    ) async throws -> MergeResult {
        try ensureNoOperation(["merge"])
        let before = try await currentCommit()
        var stashed = false
        if stashingChanges {
            do {
                try await stash(message: "Before merging \(source.name)")
                stashed = true
            } catch let error as GitError where error.kind == .nothingToStash {}
        }

        var args = ["merge", "--no-edit", mode.flag]
        if !message.trimmed.isEmpty {
            args += ["-m", message]
        }
        args.append(source.ref)
        let result = try await git(args, readOnly: false, timeout: Self.networkTimeout, allowFailure: true)
        guard result.succeeded else {
            throw await mergeFailure(args, result, mode: mode, stashed: stashed)
        }

        let head = try await git(["rev-parse", "HEAD"]).output.trimmed
        let shortHead = try await git(["rev-parse", "--short", "HEAD"]).output.trimmed
        let kind: MergeResult.Kind
        if head == before {
            kind = .upToDate
        } else {
            let parents = try await git(["rev-list", "--parents", "-n", "1", "HEAD"]).output
                .split(separator: " ").dropFirst().map(String.init)
            kind = parents.count > 1 && parents.first == before ? .merged : .fastForwarded
        }

        var stashOutcome = MergeResult.StashOutcome.none
        if stashed {
            do {
                try await popStash("stash@{0}")
                stashOutcome = .restored
            } catch {
                stashOutcome = .conflicted
            }
        }
        return MergeResult(kind: kind, head: head, shortHead: shortHead, stash: stashOutcome)
    }

    private func currentCommit() async throws -> String? {
        let result = try await git(["rev-parse", "--verify", "--quiet", "HEAD"], allowFailure: true)
        return result.succeeded ? result.output.trimmed : nil
    }

    /// Classifies a failed merge. Unresolved files mean it stopped on conflicts, whatever Git said;
    /// otherwise nothing changed, so stashed changes are put back.
    private func mergeFailure(_ args: [String], _ result: GitResult, mode: MergeMode, stashed: Bool) async -> GitError {
        var failure = error(for: args, result)
        let conflicted = await ((try? status())?.changes ?? []).filter { $0.kind == .conflicted }.map(\.path)
        if !conflicted.isEmpty || operationInProgress() == .merge {
            return GitError(
                kind: .mergeConflict(paths: conflicted),
                command: args,
                exitCode: result.exitCode,
                output: failure.output
            )
        }
        if stashed {
            try? await popStash("stash@{0}")
        }
        if mode == .fastForwardOnly, failure.kind == .divergentBranches {
            failure = GitError(kind: .notFastForward, command: args, exitCode: result.exitCode, output: failure.output)
        } else if failure.kind == .unknown, hookExists("pre-merge-commit") || hookExists("commit-msg") {
            failure = GitError(kind: .hookFailed, command: args, exitCode: result.exitCode, output: failure.output)
        }
        return failure
    }

    /// Cancels the merge in progress (`git merge --abort`), dropping any resolutions made so far.
    func abortMerge() async throws {
        guard operationInProgress() == .merge else {
            throw GitError(kind: .noMergeInProgress, command: ["merge", "--abort"])
        }
        try await git(["merge", "--abort"], readOnly: false)
    }

    /// Resolves a conflicted file by taking one side's version whole (`checkout --ours`/`--theirs`, then
    /// `add`), or deleting it when that side deleted it.
    func resolveConflict(_ change: FileChange, keeping side: ConflictSide) async throws {
        guard let conflict = change.conflict else {
            throw GitError(kind: .notConflicted, command: ["checkout", "--\(side.rawValue)", change.path])
        }
        if conflict.keepingDeletes(side) {
            try await git(["--literal-pathspecs", "rm", "--quiet", "--force", "--", change.path], readOnly: false)
        } else {
            try await git(["--literal-pathspecs", "checkout", "--\(side.rawValue)", "--", change.path], readOnly: false)
            try await git(["--literal-pathspecs", "add", "--", change.path], readOnly: false)
        }
    }

    /// Marks a conflicted file resolved as it is on disk (`git add`, or `git rm` if it's gone).
    /// The caller checks that no conflict markers are left.
    func markResolved(_ change: FileChange) async throws {
        guard change.kind == .conflicted else {
            throw GitError(kind: .notConflicted, command: ["add", change.path])
        }
        let onDisk = (try? FileManager.default.attributesOfItem(atPath: root.appendingPathComponent(change.path).path)) != nil
        if onDisk {
            try await git(["--literal-pathspecs", "add", "--", change.path], readOnly: false)
        } else {
            try await git(["--literal-pathspecs", "rm", "--quiet", "--cached", "--", change.path], readOnly: false)
        }
    }

    /// The two sides of an unfinished merge, named: the current branch and the branch being merged.
    func conflictSides() async -> ConflictSides {
        let head = try? await git(["symbolic-ref", "--quiet", "--short", "HEAD"], allowFailure: true)
        let ours = head?.succeeded == true ? head?.output.trimmed ?? "HEAD" : "HEAD"
        var theirs = "MERGE_HEAD"
        if let named = try? await git(
            ["name-rev", "--name-only", "--no-undefined", "--refs=refs/heads/*", "--refs=refs/remotes/*", "MERGE_HEAD"],
            allowFailure: true
        ), named.succeeded {
            theirs = Self.branchName(fromNameRev: named.output.trimmed)
        } else if let short = try? await git(["rev-parse", "--short", "MERGE_HEAD"], allowFailure: true), short.succeeded {
            theirs = short.output.trimmed
        }
        return ConflictSides(ours: ours, theirs: theirs)
    }

    /// `name-rev` says `remotes/origin/x` for remote branches and may add `~0` or `^0`.
    internal static func branchName(fromNameRev name: String) -> String {
        var name = name
        for suffix in ["~0", "^0"] where name.hasSuffix(suffix) {
            name.removeLast(suffix.count)
        }
        if name.hasPrefix("remotes/") {
            name.removeFirst("remotes/".count)
        }
        return name
    }
}
