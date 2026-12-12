import Foundation

/// What a commit message suggestion is written from (Phase 23): the diff of exactly the files the
/// next commit takes, the branch, and recent subjects for the repository's style.
public struct CommitMessageInput: Sendable, Equatable {
    public var branch: String?
    /// The last commit subjects on the branch, newest first.
    public var recentSubjects: [String]
    public var files: [CommitMessageFile]

    public init(branch: String?, recentSubjects: [String], files: [CommitMessageFile]) {
        self.branch = branch
        self.recentSubjects = recentSubjects
        self.files = files
    }

    /// Files that look like secrets: never read, never sent.
    public var secretPaths: [String] {
        files.filter { $0.content == .leftOut(.secret) }.map(\.path)
    }
}

/// One selected file, and how much of it goes into the prompt.
public struct CommitMessageFile: Sendable, Equatable {
    public enum Content: Sendable, Equatable {
        /// The unified diff against `HEAD`, as `commit --only` would commit it.
        case diff(String)
        /// Only the path and line counts go out.
        case leftOut(LeftOutReason)
    }

    public enum LeftOutReason: Sendable, Equatable {
        /// Looks like a key, a password file or an encrypted secret. Not even its name is sent.
        case secret
        /// A lockfile, minified bundle or file marked `linguist-generated`.
        case generated
        case binary
        case submodule
        /// No room left in the budget, or the diff alone is larger than it.
        case tooLarge
    }

    public var path: String
    public var originalPath: String?
    public var kind: ChangeKind
    public var additions: Int?
    public var deletions: Int?
    public var content: Content

    public init(
        path: String,
        originalPath: String? = nil,
        kind: ChangeKind,
        additions: Int? = nil,
        deletions: Int? = nil,
        content: Content
    ) {
        self.path = path
        self.originalPath = originalPath
        self.kind = kind
        self.additions = additions
        self.deletions = deletions
        self.content = content
    }
}

/// Which selected files are never sent, or sent only as a line count. Pure, so it's tested on its own.
public enum CommitMessageFilter {
    /// Attributes read with `git check-attr`. `hoot-private` is Hoot's own: set it in
    /// `.gitattributes` to keep a file out of suggestions. A `filter` of `git-crypt` (or any
    /// `*crypt*` filter) means the file is encrypted in the repository, so it's a secret.
    public static let attributes = ["hoot-private", "linguist-generated", "filter", "diff"]

    /// Names of files that hold keys and passwords.
    static let secretNames: Set<String> = [
        ".env", ".envrc", ".netrc", ".npmrc", ".pypirc", ".pgpass", ".htpasswd", ".git-credentials",
        "credentials", "credentials.json", "secrets.json", "secrets.yml", "secrets.yaml",
        "service-account.json", "known_hosts", "authorized_keys",
    ]
    static let secretExtensions: Set<String> = [
        "pem", "key", "p12", "pfx", "p8", "jks", "keystore", "mobileprovision", "cer", "crt", "der", "gpg", "kdbx",
    ]

    static let generatedNames: Set<String> = [
        "package-lock.json", "npm-shrinkwrap.json", "yarn.lock", "pnpm-lock.yaml", "bun.lockb", "Podfile.lock",
        "Package.resolved", "Cargo.lock", "Gemfile.lock", "composer.lock", "go.sum", "poetry.lock", "Pipfile.lock",
        "uv.lock", "mix.lock", "pubspec.lock", "flake.lock", "project.pbxproj",
    ]
    static let generatedSuffixes = [".min.js", ".min.css", ".map", ".snap", ".pb.go", ".g.dart", ".generated.swift"]

    /// Why `path` is left out of the prompt, before reading it; `nil` sends its diff.
    /// `attributes` are its `git check-attr` values (`"set"`, `"unset"`, `"unspecified"` or a value).
    public static func reason(for change: FileChange, attributes: [String: String] = [:]) -> CommitMessageFile.LeftOutReason? {
        let paths = [change.path, change.originalPath].compactMap(\.self)
        if paths.contains(where: looksSecret) || attributes["hoot-private"] == "set"
            || attributes["filter"].map({ $0.contains("crypt") }) == true
        {
            return .secret
        }
        if change.submodule != nil {
            return .submodule
        }
        if change.isBinary || attributes["diff"] == "unset" {
            return .binary
        }
        if looksGenerated(change.path) || attributes["linguist-generated"] == "set" || attributes["linguist-generated"] ==
            "true"
        {
            return .generated
        }
        return nil
    }

    /// `.env`, `.env.local`, `id_ed25519`, `server.pem`, `prod.key`… but not `.env.example`.
    public static func looksSecret(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        let samples = [".example", ".sample", ".template", ".dist", ".defaults"]
        if samples.contains(where: { name.hasSuffix($0) }) {
            return false
        }
        if secretNames.contains(name) || name.hasPrefix(".env.") {
            return true
        }
        // SSH keys: id_rsa, id_ed25519, id_ecdsa_sk and their .pub halves.
        if name.hasPrefix("id_"), ["rsa", "dsa", "ecdsa", "ed25519"].contains(where: { name.dropFirst(3).hasPrefix($0) }) {
            return true
        }
        let ext = (name as NSString).pathExtension
        return secretExtensions.contains(ext)
    }

    public static func looksGenerated(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        return generatedNames.contains(name) || generatedSuffixes.contains { name.hasSuffix($0) }
    }

    /// Parses `git check-attr -z` output: `path NUL attribute NUL value NUL`, repeated.
    public static func parseCheckAttr(_ output: String) -> [String: [String: String]] {
        let fields = output.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        var result: [String: [String: String]] = [:]
        var index = 0
        while index + 2 < fields.count {
            result[fields[index], default: [:]][fields[index + 1]] = fields[index + 2]
            index += 3
        }
        return result
    }
}
