import Foundation

extension GitRepository {
    /// How many recent subjects show the repository's style.
    public static let styleSubjectCount = 10

    /// Everything a suggestion is written from, for exactly `changes` (the files the next commit takes).
    ///
    /// Secrets are classified from their names and attributes before anything is read, so their
    /// content never leaves Git. Diffs are read one file at a time, in order, until `byteBudget` is
    /// spent; the rest go out as line counts only.
    public func commitMessageInput(
        for changes: [FileChange],
        branch: String?,
        byteBudget: Int
    ) async throws -> CommitMessageInput {
        let attributes = try await checkAttributes(changes.flatMap(\.allPaths))
        let base = try await commitMessageDiffBase()
        var remaining = byteBudget
        var files: [CommitMessageFile] = []
        for change in changes {
            var file = CommitMessageFile(
                path: change.path,
                originalPath: change.originalPath,
                kind: change.kind,
                additions: change.additions,
                deletions: change.deletions,
                content: .leftOut(.tooLarge)
            )
            if let reason = CommitMessageFilter.reason(for: change, attributes: attributes[change.path] ?? [:]) {
                file.content = .leftOut(reason)
            } else if remaining > 0, let diff = try await commitMessageDiff(change, base: base, limit: remaining) {
                remaining -= diff.utf8.count
                file.content = .diff(diff)
            }
            files.append(file)
        }
        return try await CommitMessageInput(branch: branch, recentSubjects: recentSubjects(), files: files)
    }

    /// The last subjects on `HEAD`, newest first; none before the first commit.
    public func recentSubjects(limit: Int = GitRepository.styleSubjectCount) async throws -> [String] {
        let log = try await git(["log", "-n", String(limit), "--no-merges", "--format=%s"], allowFailure: true)
        guard log.succeeded else { return [] }
        return log.output.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    private func checkAttributes(_ paths: [String]) async throws -> [String: [String: String]] {
        guard !paths.isEmpty else { return [:] }
        let result = try await git(
            ["-c", "core.quotePath=false", "check-attr", "-z"] + CommitMessageFilter.attributes + ["--"] + paths,
            allowFailure: true
        )
        return result.succeeded ? CommitMessageFilter.parseCheckAttr(result.output) : [:]
    }

    private func commitMessageDiffBase() async throws -> String {
        let head = try await git(["rev-parse", "--verify", "--quiet", "HEAD"], allowFailure: true)
        return head.succeeded ? "HEAD" : try await emptyTree()
    }

    /// The file's diff, or `nil` when it's larger than `limit` bytes.
    private func commitMessageDiff(_ change: FileChange, base: String, limit: Int) async throws -> String? {
        let counted = (change.additions ?? 0) + (change.deletions ?? 0)
        if counted > Self.diffLineLimit || (change.kind == .untracked && change.additions == nil) {
            return nil
        }
        let result: GitResult
        if change.kind == .untracked {
            result = try await git(Self.diffOptions(noIndex: true) + ["--", "/dev/null", change.path], allowFailure: true)
            guard result.exitCode <= 1 else { return nil }
        } else {
            let paths = [change.originalPath, change.path].compactMap(\.self)
            result = try await git(["--literal-pathspecs"] + Self.diffOptions(noIndex: false) + [base, "--"] + paths)
        }
        return result.stdout.count > limit ? nil : result.output
    }
}
