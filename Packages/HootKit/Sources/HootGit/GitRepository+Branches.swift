import Foundation

public extension GitRepository {
    /// Local branches first (most recent commit first), then remote branches that have no local branch.
    func branches() async throws -> [Branch] {
        let result = try await git([
            "for-each-ref",
            "--sort=-committerdate",
            "--format=\(BranchParser.format)",
            "refs/heads",
            "refs/remotes",
        ])
        return BranchParser.parse(result.output)
    }

    /// Switches to `branch`, creating a local tracking branch when `branch` is remote-only.
    func switchBranch(_ branch: Branch) async throws {
        if let operation = operationInProgress(), operation != .bisect {
            throw GitError(kind: .operationInProgress(operation), command: ["switch"])
        }
        let args = switch branch.kind {
        case .local:
            ["switch", "--", branch.name]
        case .remote:
            ["switch", "--track", "--", branch.name]
        }
        try await git(args, readOnly: false)
    }

    /// Validates `name` with `git check-ref-format --branch` and creates and checks out the new branch.
    func createBranch(_ name: String) async throws {
        if let operation = operationInProgress(), operation != .bisect {
            throw GitError(kind: .operationInProgress(operation), command: ["switch", "-c"])
        }
        guard !name.isEmpty else {
            throw GitError(kind: .invalidBranchName, command: ["check-ref-format", "--branch", name])
        }
        let check = try await git(["check-ref-format", "--branch", name], allowFailure: true)
        guard check.succeeded else {
            throw GitError(
                kind: .invalidBranchName,
                command: ["check-ref-format", "--branch", name],
                exitCode: check.exitCode,
                output: check.stderr
            )
        }
        try await git(["switch", "-c", name], readOnly: false)
    }
}

/// Parses `git for-each-ref` into local-first, remote-only-second `Branch` lists.
public enum BranchParser {
    static let fieldSeparator = "\u{1F}"
    static let recordSeparator = "\u{1E}"
    static let format = "%(refname)%1f%(committerdate:unix)%1f%(HEAD)%1f%(upstream:short)%1f%(symref)%1e"

    public static func parse(_ output: String) -> [Branch] {
        var locals: [Branch] = []
        var remotes: [Branch] = []
        var localNames: Set<String> = []
        var trackedUpstreams: Set<String> = []

        for record in output.components(separatedBy: recordSeparator) {
            let fields = record.trimmingCharacters(in: .newlines).components(separatedBy: fieldSeparator)
            guard fields.count == 5 else { continue }
            let refname = fields[0]
            let timestamp = TimeInterval(fields[1]).map { Date(timeIntervalSince1970: $0) }
            let isCurrent = fields[2] == "*"
            let upstream = fields[3].isEmpty ? nil : fields[3]
            let symref = fields[4]
            guard symref.isEmpty else { continue }

            if refname.hasPrefix("refs/heads/") {
                let name = String(refname.dropFirst("refs/heads/".count))
                guard !name.isEmpty else { continue }
                locals.append(Branch(
                    name: name,
                    kind: .local,
                    isCurrent: isCurrent,
                    upstream: upstream,
                    lastCommitDate: timestamp
                ))
                localNames.insert(name)
                if let upstream {
                    trackedUpstreams.insert(upstream)
                }
            } else if refname.hasPrefix("refs/remotes/") {
                let full = String(refname.dropFirst("refs/remotes/".count))
                guard let slash = full.firstIndex(of: "/") else { continue }
                let remote = String(full[..<slash])
                let shortName = String(full[full.index(after: slash)...])
                guard !remote.isEmpty, !shortName.isEmpty, shortName != "HEAD" else { continue }
                remotes.append(Branch(
                    name: full,
                    kind: .remote(remote: remote, shortName: shortName),
                    isCurrent: false,
                    upstream: nil,
                    lastCommitDate: timestamp
                ))
            }
        }

        let remoteOnly = remotes.filter { !trackedUpstreams.contains($0.name) && !localNames.contains($0.localName) }
        return locals + remoteOnly
    }
}
