import Foundation

/// Incoming commits and pull strategy (Phase 13): what the last fetch brought onto `@{upstream}`
/// that `HEAD` doesn't have yet, and how `git pull` will integrate them when diverged.
public extension GitRepository {
    /// Commits on `@{upstream}` not in `HEAD` (`git log HEAD..@{upstream}`). Reads only local refs
    /// from the last fetch — never touches the network.
    func incoming(limit: Int = 20) async throws -> RepoIncoming {
        let upstreamName = try await git(["rev-parse", "--abbrev-ref", "@{upstream}"], allowFailure: true)
        guard upstreamName.succeeded else {
            return RepoIncoming(commits: [])
        }
        let upstream = upstreamName.output.trimmed
        let upstreamHash = try await git(["rev-parse", "@{upstream}"], allowFailure: true)
        guard upstreamHash.succeeded else {
            return RepoIncoming(commits: [])
        }
        let upstreamCommit = upstreamHash.output.trimmed

        let args = ["log", "-n", String(limit), "--topo-order", "--format=\(LogParser.format)", "HEAD..@{upstream}"]
        let log = try await git(args, allowFailure: true)
        guard log.succeeded else {
            if log.stderr.contains("does not have any commits yet") || log.stderr.contains("unknown revision") {
                return RepoIncoming(commits: [], upstream: upstream, upstreamCommit: upstreamCommit)
            }
            throw error(for: args, log)
        }

        let commits = LogParser.parse(log.output)
        let totalCount: Int
        if commits.count >= limit {
            let count = try await git(["rev-list", "--count", "HEAD..@{upstream}"], allowFailure: true)
            totalCount = count.succeeded ? (Int(count.output.trimmed) ?? commits.count) : commits.count
        } else {
            totalCount = commits.count
        }
        return RepoIncoming(commits: commits, totalCount: totalCount, upstream: upstream, upstreamCommit: upstreamCommit)
    }

    /// The commits `HEAD` and `@{upstream}` currently point at, for caching `incoming(limit:)` per
    /// upstream commit without running `git log`.
    func incomingRefPair() async -> (head: String?, upstream: String?) {
        let head = try? await git(["rev-parse", "HEAD"], allowFailure: true)
        let upstream = try? await git(["rev-parse", "@{upstream}"], allowFailure: true)
        return (
            head?.succeeded == true ? head?.output.trimmed : nil,
            upstream?.succeeded == true ? upstream?.output.trimmed : nil
        )
    }

    /// Reads `pull.rebase` (and `branch.<name>.rebase` when set) to see whether `git pull` will
    /// merge, rebase, or ask when the branch has diverged.
    func pullBehavior() async -> PullBehavior {
        if let head = try? await git(["symbolic-ref", "--short", "HEAD"], allowFailure: true),
           head.succeeded, !head.output.trimmed.isEmpty
        {
            let branchKey = "branch.\(head.output.trimmed).rebase"
            if let branchSetting = try? await git(["config", "--get", branchKey], allowFailure: true),
               branchSetting.succeeded
            {
                return Self.parsePullRebase(branchSetting.output)
            }
        }
        let result = try? await git(["config", "--get", "pull.rebase"], allowFailure: true)
        guard let result, result.succeeded else { return .unset }
        return Self.parsePullRebase(result.output)
    }

    private static func parsePullRebase(_ raw: String) -> PullBehavior {
        switch raw.trimmed.lowercased() {
        case "false", "no", "off", "0":
            .merge
        case "true", "yes", "on", "1", "merges", "interactive", "preserve":
            .rebase
        default:
            .unset
        }
    }
}
