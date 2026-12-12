import Foundation

extension GitRepository {
    /// Past either limit a diff isn't shown; the side panel offers Open in… instead.
    public static let diffLineLimit = 5000
    public static let diffByteLimit = 1024 * 1024

    /// What the next commit would contain for `change`: `HEAD` → working tree, staged and unstaged
    /// together, as `commit --only` takes it.
    public func diff(for change: FileChange) async throws -> FileDiff {
        var diff = try await rawDiff(for: change)
        diff.path = change.path
        diff.oldPath = change.originalPath
        if case .binary = diff.content {
            let isNew = change.kind == .added || change.kind == .untracked
            let oldSize = isNew ? nil : await headSize(of: change.originalPath ?? change.path)
            diff.content = .binary(oldSize: oldSize, newSize: change.kind == .deleted ? nil : diskSize(of: change.path))
        }
        return diff
    }

    private func rawDiff(for change: FileChange) async throws -> FileDiff {
        let notShown = FileDiff(path: change.path, content: .tooLarge)
        if change.kind == .conflicted {
            return try await conflictDiff(for: change)
        }
        // Status already counted the lines: don't run a diff that would only be thrown away.
        let counted = (change.additions ?? 0) + (change.deletions ?? 0)
        if !change.isBinary, counted > Self.diffLineLimit || (change.kind == .untracked && change.additions == nil) {
            return notShown
        }

        let result: GitResult
        if change.kind == .untracked {
            // `--no-index` exits 1 when the files differ, which they always do here.
            result = try await git(Self.diffOptions(noIndex: true) + ["--", "/dev/null", change.path], allowFailure: true)
            guard result.exitCode <= 1 else { throw error(for: ["diff", "--no-index"], result) }
        } else {
            let base = try await diffBase()
            let paths = [change.originalPath, change.path].compactMap(\.self)
            result = try await git(["--literal-pathspecs"] + Self.diffOptions(noIndex: false) + [base, "--"] + paths)
        }
        if result.stdout.count > Self.diffByteLimit {
            return notShown
        }
        let files = DiffParser.parse(result.stdout, lineLimit: Self.diffLineLimit)
        // A rename can come back as a deletion and an addition when the file changed too much to match:
        // the addition is the side the user sees.
        return files.first { $0.path == change.path } ?? files.first ?? FileDiff(path: change.path, content: .text([]))
    }

    /// A file both sides changed: ours (stage 2) on the old side, theirs (stage 3) on the new (Phase 22).
    private func conflictDiff(for change: FileChange) async throws -> FileDiff {
        guard change.conflict?.hasBothSides == true else { return FileDiff(path: change.path, content: .conflicted) }
        let result = try await git(Self.diffOptions(noIndex: false) + [":2:\(change.path)", ":3:\(change.path)"])
        if result.stdout.count > Self.diffByteLimit {
            return FileDiff(path: change.path, content: .tooLarge)
        }
        var diff = DiffParser.parse(result.stdout, lineLimit: Self.diffLineLimit).first
            ?? FileDiff(path: change.path, content: .text([]))
        diff.path = change.path
        diff.conflictSides = await conflictSides()
        return diff
    }

    /// The same output whatever the user's diff settings: no colour, no external diff or textconv
    /// driver, `a/` and `b/` prefixes, renames found, 3 lines of context, submodules as one line.
    static func diffOptions(noIndex: Bool) -> [String] {
        [
            "-c", "core.quotePath=false",
            "diff", "--no-color", "--no-ext-diff", "--no-textconv", "--src-prefix=a/", "--dst-prefix=b/",
            "-U3", "--submodule=short",
        ] + (noIndex ? ["--no-index"] : ["-M"])
    }

    /// `HEAD`, or the empty tree before the first commit.
    private func diffBase() async throws -> String {
        let head = try await git(["rev-parse", "--verify", "--quiet", "HEAD"], allowFailure: true)
        if head.succeeded {
            return "HEAD"
        }
        return try await emptyTree()
    }

    /// The empty tree's hash, for SHA-1 and SHA-256 repositories alike (`hash-object` reads the empty stdin).
    func emptyTree() async throws -> String {
        try await git(["hash-object", "-t", "tree", "--stdin"]).output.trimmed
    }

    private func headSize(of path: String) async -> Int? {
        await blobSize(of: path, at: "HEAD")
    }

    /// The size of `path` in `revision`, or `nil` if it isn't there.
    func blobSize(of path: String, at revision: String) async -> Int? {
        guard let result = try? await git(["cat-file", "-s", "\(revision):\(path)"], allowFailure: true), result.succeeded else {
            return nil
        }
        return Int(result.output.trimmed)
    }

    private func diskSize(of path: String) -> Int? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: root.appendingPathComponent(path).path)
        return (attributes?[.size] as? NSNumber)?.intValue
    }
}
