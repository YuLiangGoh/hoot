import Foundation

public extension GitRepository {
    /// Every local branch, remote branch and tag (with annotated tags peeled to their commit), plus `HEAD`.
    func refs() async throws -> GraphRefs {
        async let refsResult = git([
            "for-each-ref",
            "--sort=-creatordate",
            "--format=\(GraphRefParser.format)",
            "refs/heads",
            "refs/remotes",
            "refs/tags",
        ])
        async let headCommitResult = git(["rev-parse", "--verify", "--quiet", "HEAD"], allowFailure: true)
        async let headBranchResult = git(["symbolic-ref", "--quiet", "HEAD"], allowFailure: true)

        let parsedRefs = try await GraphRefParser.parse(refsResult.output)
        let headCommitOutput = try await headCommitResult
        let headBranchOutput = try await headBranchResult

        let headCommit = headCommitOutput.succeeded ? headCommitOutput.output.trimmed : nil
        let validHeadCommit = headCommit?.isEmpty == true ? nil : headCommit
        let headBranch = validHeadCommit != nil && headBranchOutput.succeeded ? headBranchOutput.output.trimmed : nil
        return GraphRefs(
            refs: parsedRefs,
            headCommit: validHeadCommit,
            headBranch: headBranch?.isEmpty == true ? nil : headBranch
        )
    }

    /// Opens a streamed `git log --topo-order` over `refs` (or `--all` when `refs` is `nil`).
    ///
    /// Pass an empty array to get an immediately-exhausted empty stream.
    func graphLog(refs: [String]? = nil) throws -> GraphLogStream {
        if let refs, refs.isEmpty {
            return .empty()
        }
        var args = [
            "log",
            "--topo-order",
            "-z",
            "--format=\(GraphCommitParser.format)",
        ]
        if let refs {
            args.append(contentsOf: refs)
        } else {
            args.append("--all")
        }
        args.append("--")
        return try GraphLogStream(runner: runner, directory: root, arguments: args)
    }

    /// Searches commits by message, author, or commit hash prefix across `refs` (or `--all` when `refs` is `nil`),
    /// capped at `limit` results (default 200).
    func searchCommits(_ query: String, refs: [String]? = nil, limit: Int = 200) async throws -> [Commit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, limit > 0 else { return [] }
        if let refs, refs.isEmpty {
            return []
        }

        let refArgs: [String] = refs ?? ["--all"]
        let baseArgs = [
            "log",
            "--topo-order",
            "-n",
            String(limit),
            "--regexp-ignore-case",
            "--fixed-strings",
            "-z",
            "--format=\(GraphCommitParser.format)",
        ]

        // Run message search, author search, and (if hex) hash prefix resolution concurrently.
        async let byMessage = git(baseArgs + ["--grep=\(trimmed)"] + refArgs + ["--"], allowFailure: true)
        async let byAuthor = git(baseArgs + ["--author=\(trimmed)"] + refArgs + ["--"], allowFailure: true)
        async let byHash: Commit? = resolveCommitHashPrefix(trimmed, refs: refs)

        var seen: Set<String> = []
        var results: [Commit] = []

        if let hashMatch = try await byHash, seen.insert(hashMatch.hash).inserted {
            results.append(hashMatch)
        }

        let messageResult = try await byMessage
        if messageResult.succeeded {
            for commit in GraphCommitParser.parse(messageResult.stdout) where seen.insert(commit.hash).inserted {
                results.append(commit)
                if results.count >= limit {
                    return results
                }
            }
        }

        let authorResult = try await byAuthor
        if authorResult.succeeded {
            for commit in GraphCommitParser.parse(authorResult.stdout) where seen.insert(commit.hash).inserted {
                results.append(commit)
                if results.count >= limit {
                    return results
                }
            }
        }

        return results
    }

    private func resolveCommitHashPrefix(_ prefix: String, refs: [String]?) async throws -> Commit? {
        guard (4 ... 40).contains(prefix.count), prefix.allSatisfy(\.isHexDigit) else {
            return nil
        }
        let rev = try await git(["rev-parse", "--verify", "--quiet", "\(prefix)^{commit}"], allowFailure: true)
        guard rev.succeeded else { return nil }
        let hash = rev.output.trimmed
        guard !hash.isEmpty else { return nil }

        // If filtered to specific refs, check that the commit is reachable from at least one of them.
        if let refs {
            var reachable = false
            for ref in refs {
                let check = try await git(["merge-base", "--is-ancestor", hash, ref], allowFailure: true)
                if check.succeeded {
                    reachable = true
                    break
                }
            }
            guard reachable else { return nil }
        }

        let log = try await git([
            "log",
            "-1",
            "-z",
            "--format=\(GraphCommitParser.format)",
            hash,
            "--",
        ], allowFailure: true)
        guard log.succeeded else { return nil }
        return GraphCommitParser.parse(log.stdout).first
    }
}
