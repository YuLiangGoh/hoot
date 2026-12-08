import Foundation

/// Who wrote or committed a commit, and when.
public struct Signature: Sendable, Equatable {
    public var name: String
    public var email: String
    public var date: Date

    public init(name: String, email: String, date: Date) {
        self.name = name
        self.email = email
        self.date = date
    }
}

/// One file a commit changed, against its first parent (or the empty tree for a root commit).
public struct CommitFile: Sendable, Equatable, Identifiable {
    /// Path relative to the repository root, after the commit.
    public var path: String
    /// The old path, for renames.
    public var oldPath: String?
    public var kind: ChangeKind
    /// `nil` for binary files.
    public var additions: Int?
    public var deletions: Int?
    public var isBinary: Bool

    public var id: String {
        path
    }

    public init(
        path: String,
        oldPath: String? = nil,
        kind: ChangeKind,
        additions: Int? = nil,
        deletions: Int? = nil,
        isBinary: Bool = false
    ) {
        self.path = path
        self.oldPath = oldPath
        self.kind = kind
        self.additions = additions
        self.deletions = deletions
        self.isBinary = isBinary
    }

    /// Every path the file had, for limiting a diff to it: both sides of a rename.
    public var allPaths: [String] {
        [oldPath, path].compactMap(\.self)
    }
}

/// Everything the side panel shows about one commit (Phase 12).
public struct CommitDetail: Sendable, Equatable {
    public var hash: String
    public var shortHash: String
    /// Empty for a root commit; two or more for a merge.
    public var parents: [String]
    public var subject: String
    /// The message after the subject line, without the blank line between. Empty if none.
    public var body: String
    public var author: Signature
    public var committer: Signature
    /// Changed files against the first parent, at most `GitRepository.commitFileLimit`.
    public var files: [CommitFile]
    /// How many files changed in all, which can be more than `files` holds.
    public var fileCount: Int

    public init(
        hash: String,
        shortHash: String,
        parents: [String],
        subject: String,
        body: String,
        author: Signature,
        committer: Signature,
        files: [CommitFile],
        fileCount: Int? = nil
    ) {
        self.hash = hash
        self.shortHash = shortHash
        self.parents = parents
        self.subject = subject
        self.body = body
        self.author = author
        self.committer = committer
        self.files = files
        self.fileCount = fileCount ?? files.count
    }

    public var isMerge: Bool {
        parents.count > 1
    }

    public var isRoot: Bool {
        parents.isEmpty
    }

    /// Someone other than the author committed it: a rebase, a cherry-pick, a patch applied by a maintainer.
    public var committedBySomeoneElse: Bool {
        author.name != committer.name || author.email != committer.email
    }

    /// "Merge of feature/x into main", read from the message Git writes for merges. `nil` for other commits.
    public var mergeDescription: String? {
        guard isMerge else { return nil }
        return Self.mergeDescription(subject: subject, parents: parents)
    }

    static func mergeDescription(subject: String, parents: [String]) -> String {
        let short = { (hash: String) in String(hash.prefix(7)) }
        let fallback = "Merge of \(parents.dropFirst().map(short).joined(separator: ", ")) into \(short(parents[0]))"
        // "Merge pull request #12 from owner/feature-x"
        if subject.hasPrefix("Merge pull request "), let from = subject.range(of: " from ") {
            let number = subject[subject.index(subject.startIndex, offsetBy: 19) ..< from.lowerBound]
            return "Merge of \(subject[from.upperBound...]) (pull request \(number))"
        }
        // "Merge branch 'x' into main", "Merge remote-tracking branch 'origin/x'", "Merge branch 'x' of url into y",
        // "Merge tag 'v1.2'", "Merge branches 'a' and 'b' into main"
        let prefixes = ["Merge remote-tracking branch ", "Merge branches ", "Merge branch ", "Merge tag "]
        guard let prefix = prefixes.first(where: subject.hasPrefix) else { return fallback }
        var rest = subject.dropFirst(prefix.count)
        var target: Substring?
        if let into = rest.range(of: " into ", options: .backwards) {
            target = rest[into.upperBound...]
            rest = rest[..<into.lowerBound]
        }
        if let source = rest.range(of: " of ") {
            rest = rest[..<source.lowerBound]
        }
        let merged = rest.replacingOccurrences(of: "'", with: "")
        guard !merged.isEmpty else { return fallback }
        return target.map { "Merge of \(merged) into \($0)" } ?? "Merge of \(merged)"
    }
}

/// Parses the commit detail commands' output.
enum CommitDetailParser {
    /// hash, short hash, parents, author name, email, date, committer name, email, date, then the raw message.
    static let format = "%H%x00%h%x00%P%x00%an%x00%ae%x00%aI%x00%cn%x00%ce%x00%cI%x00%B"

    static func parseHeader(_ data: Data) -> CommitDetail? {
        let fields = data.split(separator: 0, maxSplits: 9, omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) }
        let formatter = ISO8601DateFormatter()
        guard fields.count == 10,
              let authorDate = formatter.date(from: fields[5]),
              let commitDate = formatter.date(from: fields[8])
        else { return nil }
        let (subject, body) = splitMessage(fields[9])
        return CommitDetail(
            hash: fields[0].trimmingCharacters(in: .whitespacesAndNewlines),
            shortHash: fields[1],
            parents: fields[2].split(separator: " ").map(String.init),
            subject: subject,
            body: body,
            author: Signature(name: fields[3], email: fields[4], date: authorDate),
            committer: Signature(name: fields[6], email: fields[7], date: commitDate),
            files: []
        )
    }

    /// The subject is the first paragraph joined onto one line, as Git's `%s` does; the body is the rest.
    static func splitMessage(_ message: String) -> (subject: String, body: String) {
        let text = message.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let paragraphEnd = text.range(of: "\n\n")
        let first = paragraphEnd.map { text[..<$0.lowerBound] } ?? text[...]
        let subject = first.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
        let body = paragraphEnd.map { String(text[$0.upperBound...]).trimmingCharacters(in: .newlines) } ?? ""
        return (subject, body)
    }

    /// `git diff --name-status -z`: "M\0path\0", "R087\0old\0new\0".
    static func parseNameStatus(_ data: Data) -> [CommitFile] {
        var fields = data.split(separator: 0, omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) }[...]
        var files: [CommitFile] = []
        while let status = fields.popFirst(), let letter = status.first {
            guard let path = fields.popFirst() else { break }
            switch letter {
            case "R", "C":
                guard let new = fields.popFirst() else { break }
                files.append(CommitFile(path: new, oldPath: letter == "R" ? path : nil, kind: letter == "R" ? .renamed : .added))
            case "A": files.append(CommitFile(path: path, kind: .added))
            case "D": files.append(CommitFile(path: path, kind: .deleted))
            case "U": files.append(CommitFile(path: path, kind: .conflicted))
            default: files.append(CommitFile(path: path, kind: .modified)) // M, T (type change)
            }
        }
        return files
    }
}
