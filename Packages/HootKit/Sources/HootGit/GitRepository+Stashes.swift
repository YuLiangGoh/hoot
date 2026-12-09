import Foundation

/// Stash commands and parsers (Phase 15).
public extension GitRepository {
    /// Stashes tracked and untracked changes, with an optional message.
    func stash(message: String? = nil) async throws {
        if let operation = operationInProgress(), operation != .bisect {
            throw GitError(kind: .operationInProgress(operation), command: ["stash", "push"])
        }
        var args = ["stash", "push", "--include-untracked"]
        if let trimmed = message?.trimmed, !trimmed.isEmpty {
            args += ["-m", trimmed]
        }
        let result = try await git(args, readOnly: false)
        if result.output.contains("No local changes to save") {
            throw GitError(kind: .nothingToStash, command: args, exitCode: result.exitCode, output: result.output)
        }
    }

    /// All stash entries, newest (`stash@{0}`) first.
    func stashes() async throws -> [Stash] {
        let result = try await git(["stash", "list", "--format=\(StashParser.format)"])
        return StashParser.parse(result.output)
    }

    /// Applies and drops `ref`. If Git hits conflicts, it keeps the stash in place and throws `.mergeConflict`.
    func popStash(_ ref: String) async throws {
        if let operation = operationInProgress(), operation != .bisect {
            throw GitError(kind: .operationInProgress(operation), command: ["stash", "pop", ref])
        }
        try await git(["stash", "pop", ref], readOnly: false)
    }

    /// Applies `ref`, keeping it in the stash list.
    func applyStash(_ ref: String) async throws {
        if let operation = operationInProgress(), operation != .bisect {
            throw GitError(kind: .operationInProgress(operation), command: ["stash", "apply", ref])
        }
        try await git(["stash", "apply", ref], readOnly: false)
    }

    /// Permanently removes `ref` from the stash list.
    func dropStash(_ ref: String) async throws {
        try await git(["stash", "drop", ref], readOnly: false)
    }

    /// The unified diff of `ref`, including untracked files on Git 2.32+.
    /// On older Git versions, falls back to tracked files only with `untrackedOmitted = true`.
    func stashDiff(_ ref: String) async throws -> StashDiff {
        // Use config overrides instead of `--src-prefix`/`--dst-prefix`, which `git stash show`
        // mishandles in some Git versions when forwarding options to diff.
        let prefixArgs = [
            "-c", "core.quotePath=false",
            "-c", "diff.noprefix=false",
            "-c", "diff.mnemonicPrefix=false",
            "stash", "show",
        ]
        let diffFlags = [
            "-p", "--no-color", "--no-ext-diff", "--no-textconv",
            "-U3", "--submodule=short", ref,
        ]
        var untrackedOmitted = false
        var result = try await git(prefixArgs + ["--include-untracked"] + diffFlags, allowFailure: true)
        if !result.succeeded, Self.isUnsupportedUntrackedOption(result.stderr) {
            untrackedOmitted = true
            result = try await git(prefixArgs + diffFlags, allowFailure: true)
        }
        guard result.succeeded else {
            throw error(for: ["stash", "show", "-p", ref], result)
        }
        if result.stdout.count > Self.diffByteLimit {
            return StashDiff(files: [], untrackedOmitted: untrackedOmitted, isTooLarge: true)
        }
        let files = DiffParser.parse(result.stdout, lineLimit: Self.diffLineLimit)
        return StashDiff(files: files, untrackedOmitted: untrackedOmitted, isTooLarge: false)
    }

    private static func isUnsupportedUntrackedOption(_ stderr: String) -> Bool {
        let lower = stderr.lowercased()
        return lower.contains("unknown option") || lower.contains("unrecognized")
            || lower.contains("usage: git stash show")
    }
}

/// Parses `git stash list` output into `Stash` values.
public enum StashParser {
    static let fieldSeparator = "\u{1F}"
    static let recordSeparator = "\u{1E}"
    static let format = "%gd%x1f%H%x1f%ct%x1f%gs%x1e"

    public static func parse(_ output: String) -> [Stash] {
        var result: [Stash] = []
        for (fallbackIndex, record) in output.components(separatedBy: recordSeparator).enumerated() {
            let trimmed = record.trimmingCharacters(in: .newlines)
            guard !trimmed.isEmpty else { continue }
            let fields = trimmed.components(separatedBy: fieldSeparator)
            guard fields.count == 4 else { continue }
            let ref = fields[0]
            let hash = fields[1]
            let timestamp = TimeInterval(fields[2]) ?? 0
            let rawSubject = fields[3]
            guard !ref.isEmpty, !hash.isEmpty else { continue }

            let index = Self.parseIndex(from: ref) ?? fallbackIndex
            let (branch, message) = Self.parseSubject(rawSubject)
            result.append(Stash(
                index: index,
                ref: ref,
                hash: hash,
                message: message,
                branch: branch,
                date: Date(timeIntervalSince1970: timestamp)
            ))
        }
        return result
    }

    /// Extracts `0` from `"stash@{0}"`.
    static func parseIndex(from ref: String) -> Int? {
        guard let open = ref.firstIndex(of: "{"), let close = ref.firstIndex(of: "}"), open < close else {
            return nil
        }
        return Int(ref[ref.index(after: open) ..< close])
    }

    /// Splits `"On main: WIP login"` or `"WIP on feat/x: a1b2c3d Subject"` into `(branch, message)`.
    static func parseSubject(_ raw: String) -> (branch: String?, message: String) {
        for prefix in ["On ", "WIP on "] where raw.hasPrefix(prefix) {
            let rest = raw.dropFirst(prefix.count)
            guard let colonRange = rest.range(of: ": ") else { continue }
            let rawBranch = String(rest[..<colonRange.lowerBound])
            let branch = rawBranch == "(no branch)" || rawBranch.isEmpty ? nil : rawBranch
            let message = String(rest[colonRange.upperBound...])
            return (branch, message.isEmpty ? raw : message)
        }
        return (nil, raw)
    }
}
