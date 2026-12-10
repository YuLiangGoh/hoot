import Foundation

/// Parses `git status --porcelain=v2 --branch -z --untracked-files=all`.
///
/// Format reference: https://git-scm.com/docs/git-status#_porcelain_format_version_2
public enum StatusParser {
    public static func parse(_ data: Data) -> (branch: BranchStatus, changes: [FileChange]) {
        var branch = BranchStatus()
        var changes: [FileChange] = []
        var fields = data.split(separator: 0, omittingEmptySubsequences: true)
            .map { String(decoding: $0, as: UTF8.self) }[...]

        while let entry = fields.popFirst() {
            if entry.hasPrefix("#") {
                parseHeader(entry, into: &branch)
            } else if let change = parseEntry(entry, remaining: &fields) {
                changes.append(change)
            }
        }
        return (branch, changes)
    }

    /// One file entry. Rename entries consume the next field, which holds the original path.
    private static func parseEntry(_ entry: String, remaining fields: inout ArraySlice<String>) -> FileChange? {
        switch entry.first {
        case "1":
            // 1 XY sub mH mI mW hH hI path
            let parts = entry.split(separator: " ", maxSplits: 8, omittingEmptySubsequences: false)
            guard parts.count == 9 else { return nil }
            let code = String(parts[1])
            return FileChange(
                path: String(parts[8]),
                kind: kind(forOrdinary: code),
                statusCode: code,
                submodule: SubmoduleChange(field: parts[2])
            )
        case "2":
            // 2 XY sub mH mI mW hH hI Xscore path, then a separate NUL-terminated field with the original path
            let parts = entry.split(separator: " ", maxSplits: 9, omittingEmptySubsequences: false)
            let original = fields.popFirst()
            guard parts.count == 10 else { return nil }
            let isCopy = parts[8].hasPrefix("C")
            return FileChange(
                path: String(parts[9]),
                originalPath: isCopy ? nil : original,
                kind: isCopy ? .added : .renamed,
                statusCode: String(parts[1]),
                submodule: SubmoduleChange(field: parts[2])
            )
        case "u":
            // u XY sub m1 m2 m3 mW h1 h2 h3 path
            let parts = entry.split(separator: " ", maxSplits: 10, omittingEmptySubsequences: false)
            guard parts.count == 11 else { return nil }
            return FileChange(path: String(parts[10]), kind: .conflicted, statusCode: String(parts[1]))
        case "?":
            return FileChange(path: String(entry.dropFirst(2)), kind: .untracked, statusCode: "??")
        default:
            return nil // "!" ignored files, or anything newer we don't know
        }
    }

    private static func parseHeader(_ line: String, into branch: inout BranchStatus) {
        let parts = line.split(separator: " ", maxSplits: 2)
        guard parts.count >= 3 else { return }
        let value = String(parts[2])
        switch parts[1] {
        case "branch.oid": branch.commit = value == "(initial)" ? nil : value
        case "branch.head": branch.head = value == "(detached)" ? nil : value
        case "branch.upstream": branch.upstream = value
        case "branch.ab":
            let counts = value.split(separator: " ")
            if counts.count == 2 {
                branch.ahead = Int(counts[0].dropFirst()) ?? 0
                branch.behind = Int(counts[1].dropFirst()) ?? 0
            }
        default: break
        }
    }

    /// Ordinary entries: X is the index status, Y the worktree status, "." means unchanged.
    static func kind(forOrdinary code: String) -> ChangeKind {
        let index = code.first ?? "."
        let worktree = code.last ?? "."
        if index == "D" || worktree == "D" {
            return .deleted
        }
        if index == "A" {
            return .added
        }
        return .modified
    }
}

/// Parses `git diff --numstat -z` into per-path line counts.
public enum NumstatParser {
    public struct Entry: Sendable, Equatable {
        public let path: String
        public let additions: Int?
        public let deletions: Int?
        public var isBinary: Bool {
            additions == nil && deletions == nil
        }
    }

    public static func parse(_ data: Data) -> [Entry] {
        var fields = data.split(separator: 0, omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) }[...]
        var entries: [Entry] = []
        while let field = fields.popFirst() {
            // "added<TAB>deleted<TAB>path", or for renames "added<TAB>deleted<TAB>" then old\0new\0.
            let parts = field.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3 else { continue }
            var path = String(parts[2])
            if path.isEmpty {
                _ = fields.popFirst() // old path
                path = fields.popFirst() ?? ""
            }
            guard !path.isEmpty else { continue }
            entries.append(Entry(path: path, additions: Int(parts[0]), deletions: Int(parts[1])))
        }
        return entries
    }
}

/// Parses the custom `git log` format used by `GitRepository.history`.
public enum LogParser {
    static let fieldSeparator = "\u{1F}"
    static let recordSeparator = "\u{1E}"
    /// hash, short hash, subject, author name, author email, author date (strict ISO 8601), parents.
    static let format = "%H%x1f%h%x1f%s%x1f%an%x1f%ae%x1f%aI%x1f%P%x1e"

    public static func parse(_ output: String) -> [Commit] {
        let formatter = ISO8601DateFormatter()
        return output.components(separatedBy: recordSeparator).compactMap { record in
            let fields = record.trimmingCharacters(in: .newlines).components(separatedBy: fieldSeparator)
            guard fields.count == 7, let date = formatter.date(from: fields[5]) else { return nil }
            return Commit(
                hash: fields[0],
                shortHash: fields[1],
                subject: fields[2],
                authorName: fields[3],
                authorEmail: fields[4],
                date: date,
                parents: fields[6].split(separator: " ").map(String.init)
            )
        }
    }
}
