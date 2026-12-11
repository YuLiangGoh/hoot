import Foundation

/// Commit detail (Phase 12): one commit's message, people and files, a file's diff in it, and Revert.
public extension GitRepository {
    /// A commit lists at most this many files; past it, "and N more files".
    static let commitFileLimit = 1000

    /// The commit's full message, author (and committer), parents and changed files with line counts.
    ///
    /// Files are against the first parent: for a merge, what it brought into the branch; for a root
    /// commit, against the empty tree, so every file shows as added.
    func commitDetail(_ hash: String) async throws -> CommitDetail {
        let show = try await git(
            [
                "-c",
                "core.quotePath=false",
                "show",
                "-s",
                "--no-show-signature",
                "--format=\(CommitDetailParser.format)",
                hash,
                "--",
            ]
        )
        guard var detail = CommitDetailParser.parseHeader(show.stdout) else {
            throw GitError(kind: .unknown, command: ["show", hash], output: show.output)
        }
        let base = try await commitBase(detail)
        let range = [base, detail.hash]
        let options = ["--no-ext-diff", "--no-textconv", "--no-relative", "-M", "-z"]
        async let names = git(["-c", "core.quotePath=false", "diff", "--name-status"] + options + range)
        async let counts = git(["-c", "core.quotePath=false", "diff", "--numstat"] + options + range)
        let files = try await CommitDetailParser.parseNameStatus(names.stdout)
        let numbers = try await Dictionary(
            NumstatParser.parse(counts.stdout).map { ($0.path, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        detail.fileCount = files.count
        detail.files = files.prefix(Self.commitFileLimit).map { file in
            var file = file
            if let entry = numbers[file.path] {
                file.additions = entry.additions
                file.deletions = entry.deletions
                file.isBinary = entry.isBinary
            }
            return file
        }
        return detail
    }

    /// What one file of `commit` changed, against the same base as `commitDetail`'s file list.
    func diff(of file: CommitFile, in commit: CommitDetail) async throws -> FileDiff {
        var diff = try await rawDiff(of: file, in: commit)
        diff.path = file.path
        diff.oldPath = file.oldPath
        if case .binary = diff.content {
            let base = try await commitBase(commit)
            let oldSize = file.kind == .added ? nil : await blobSize(of: file.oldPath ?? file.path, at: base)
            let newSize = file.kind == .deleted ? nil : await blobSize(of: file.path, at: commit.hash)
            diff.content = .binary(oldSize: oldSize, newSize: newSize)
        }
        return diff
    }

    private func rawDiff(of file: CommitFile, in commit: CommitDetail) async throws -> FileDiff {
        let notShown = FileDiff(path: file.path, content: .tooLarge)
        if !file.isBinary, (file.additions ?? 0) + (file.deletions ?? 0) > Self.diffLineLimit {
            return notShown
        }
        let base = try await commitBase(commit)
        let result = try await git(
            ["--literal-pathspecs"] + Self.diffOptions(noIndex: false) + [base, commit.hash, "--"] + file.allPaths
        )
        if result.stdout.count > Self.diffByteLimit {
            return notShown
        }
        let files = DiffParser.parse(result.stdout, lineLimit: Self.diffLineLimit)
        return files.first { $0.path == file.path } ?? files.first ?? FileDiff(path: file.path, content: .text([]))
    }

    /// The first parent, or the empty tree for a root commit.
    private func commitBase(_ commit: CommitDetail) async throws -> String {
        if let parent = commit.parents.first {
            return parent
        }
        return try await emptyTree()
    }

    /// Makes a new commit that undoes `hash` (`git revert --no-edit`). Nothing is pushed.
    ///
    /// Refused for a merge commit (which side to keep is a choice for Terminal) and while a merge,
    /// rebase, cherry-pick or revert is unfinished. A revert that conflicts stops like a merge:
    /// the conflicted files are left to resolve and `REVERT_HEAD` marks it as unfinished.
    /// - Returns: The new commit's hash.
    @discardableResult
    func revert(_ hash: String) async throws -> String {
        let command = ["revert", hash]
        if let operation = operationInProgress(), operation != .bisect {
            throw GitError(kind: .operationInProgress(operation), command: command)
        }
        let parents = try await git(["rev-list", "--parents", "-n", "1", hash, "--"]).output.split(separator: " ")
        if parents.count > 2 {
            throw GitError(kind: .cannotRevertMerge, command: command)
        }
        let args = ["revert", "--no-edit", hash]
        let result = try await git(args, readOnly: false, timeout: Self.networkTimeout, allowFailure: true)
        guard result.succeeded else {
            let failure = error(for: args, result)
            let conflicted = await ((try? status())?.changes ?? []).filter { $0.kind == .conflicted }.map(\.path)
            if !conflicted.isEmpty {
                throw GitError(
                    kind: .mergeConflict(paths: conflicted),
                    command: args,
                    exitCode: result.exitCode,
                    output: failure.output
                )
            }
            if failure.kind == .unknown, hookExists("pre-commit") || hookExists("commit-msg") {
                throw GitError(kind: .hookFailed, command: args, exitCode: result.exitCode, output: failure.output)
            }
            throw failure
        }
        return try await git(["rev-parse", "HEAD"]).output.trimmed
    }

    // MARK: - Remote on the web

    /// Where the current branch's commits can be seen on the web: the upstream's remote, or `origin`
    /// (or the only remote) when there's no upstream. `nil` when it isn't on GitHub, GitLab or Bitbucket.
    func webRemote() async -> RemoteWebURL? {
        await remoteURLCandidates().lazy.compactMap(RemoteWebURL.init(remoteURL:)).first
    }

    /// The same remote's repository page on any host, for pull request status on hosts added in
    /// Settings → Accounts (a self-hosted GitLab, GitHub Enterprise).
    func remotePage() async -> URL? {
        await remoteURLCandidates().lazy.compactMap(RemoteWebURL.page(remoteURL:)).first
    }

    private func remoteURLCandidates() async -> [String] {
        guard let remote = await remoteForWeb() else { return [] }
        // `get-url` applies `insteadOf` rewrites, which can turn a shorthand into a real URL;
        // the configured URL is the fallback when the rewrite points somewhere local.
        var candidates: [String] = []
        if let rewritten = try? await git(["remote", "get-url", remote], allowFailure: true), rewritten.succeeded {
            candidates.append(rewritten.output.trimmed)
        }
        if let configured = try? await git(["config", "--get", "remote.\(remote).url"], allowFailure: true),
           configured.succeeded
        {
            candidates.append(configured.output.trimmed)
        }
        return candidates
    }

    func remoteForWeb() async -> String? {
        if let head = try? await git(["symbolic-ref", "--quiet", "--short", "HEAD"], allowFailure: true), head.succeeded,
           let remote = try? await git(["config", "--get", "branch.\(head.output.trimmed).remote"], allowFailure: true),
           remote.succeeded, remote.output.trimmed != "."
        {
            return remote.output.trimmed
        }
        return try? await defaultRemote()
    }
}
