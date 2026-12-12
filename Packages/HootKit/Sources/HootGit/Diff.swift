import Foundation

/// What the next commit would change in one file: `HEAD` → working tree, staged and unstaged
/// together, which is what `commit --only` takes.
public struct FileDiff: Sendable, Equatable {
    /// Path relative to the repository root.
    public var path: String
    /// The old path, for renames.
    public var oldPath: String?
    /// "100644", "100755", "120000" (symlink)… `nil` when the file doesn't exist on that side.
    public var oldMode: String?
    public var newMode: String?
    public var content: DiffContent
    /// For a file both sides of a merge changed: `content` compares ours (old) with theirs (new).
    public var conflictSides: ConflictSides?

    public var isNew: Bool {
        oldMode == nil && newMode != nil
    }

    public var isDeleted: Bool {
        oldMode != nil && newMode == nil
    }

    public var modeChanged: Bool {
        oldMode != nil && newMode != nil && oldMode != newMode
    }

    public init(
        path: String,
        oldPath: String? = nil,
        oldMode: String? = nil,
        newMode: String? = nil,
        content: DiffContent,
        conflictSides: ConflictSides? = nil
    ) {
        self.conflictSides = conflictSides
        self.path = path
        self.oldPath = oldPath
        self.oldMode = oldMode
        self.newMode = newMode
        self.content = content
    }
}

public enum DiffContent: Sendable, Equatable {
    /// Lines that changed. Empty when only the mode changed, or for an empty new file.
    case text([DiffHunk])
    /// Sizes in bytes, `nil` on the side where the file doesn't exist.
    case binary(oldSize: Int?, newSize: Int?)
    /// The submodule points at another commit, or has changes of its own (`isDirty`).
    case submodule(oldCommit: String?, newCommit: String?, isDirty: Bool)
    /// Unmerged, with only one side to show (deleted on the other): resolved in the editor or by keeping a side.
    case conflicted
    /// Over `GitRepository.diffLineLimit` lines or `diffByteLimit` bytes.
    case tooLarge
}

/// One `@@ -a,b +c,d @@ context` block.
public struct DiffHunk: Sendable, Equatable {
    public var oldStart: Int
    public var oldCount: Int
    public var newStart: Int
    public var newCount: Int
    /// What git shows after the second `@@`: usually the enclosing function. Empty if none.
    public var context: String
    public var lines: [DiffLine]

    public init(oldStart: Int, oldCount: Int, newStart: Int, newCount: Int, context: String = "", lines: [DiffLine]) {
        self.oldStart = oldStart
        self.oldCount = oldCount
        self.newStart = newStart
        self.newCount = newCount
        self.context = context
        self.lines = lines
    }

    /// The header as git writes it, without the context.
    public var range: String {
        "@@ -\(oldStart),\(oldCount) +\(newStart),\(newCount) @@"
    }
}

public struct DiffLine: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case context, added, removed
    }

    public var kind: Kind
    /// The line without its marker or line ending.
    public var text: String
    /// Line numbers in the old and new file; `nil` on the side the line isn't in.
    public var oldNumber: Int?
    public var newNumber: Int?
    /// Ends in CRLF. The `\r` is left out of `text`, so a change of line endings alone shows up here.
    public var endsWithCR: Bool
    /// The last line of its file, with no newline after it ("\ No newline at end of file").
    public var noNewlineAtEnd: Bool

    public init(
        kind: Kind,
        text: String,
        oldNumber: Int? = nil,
        newNumber: Int? = nil,
        endsWithCR: Bool = false,
        noNewlineAtEnd: Bool = false
    ) {
        self.kind = kind
        self.text = text
        self.oldNumber = oldNumber
        self.newNumber = newNumber
        self.endsWithCR = endsWithCR
        self.noNewlineAtEnd = noNewlineAtEnd
    }
}

public extension FileChange {
    /// Some of the change is staged and some isn't (porcelain "MM", "AM", "RM"…). Hoot commits the
    /// whole file, so the row says so.
    var isPartlyStaged: Bool {
        guard kind != .untracked, kind != .conflicted, statusCode.count == 2 else { return false }
        return statusCode.first != "." && statusCode.last != "."
    }
}

/// The diff of a stash entry (`git stash show -p --include-untracked`, Phase 15).
public struct StashDiff: Sendable, Equatable {
    public var files: [FileDiff]
    /// True on Git older than 2.32, where `--include-untracked` isn't supported and only tracked files show.
    public var untrackedOmitted: Bool
    /// True when the raw diff exceeded `GitRepository.diffByteLimit`.
    public var isTooLarge: Bool

    public init(files: [FileDiff], untrackedOmitted: Bool = false, isTooLarge: Bool = false) {
        self.files = files
        self.untrackedOmitted = untrackedOmitted
        self.isTooLarge = isTooLarge
    }
}
