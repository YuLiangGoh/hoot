import Darwin
import Foundation

/// A local branch, remote branch, or tag shown in the full graph window's sidebar and row badges.
public struct GraphRef: Sendable, Equatable, Hashable, Identifiable {
    public enum Kind: Sendable, Equatable, Hashable {
        case localBranch
        case remoteBranch(remote: String, shortName: String)
        case tag
    }

    /// Full ref name, e.g. `"refs/heads/main"`, `"refs/remotes/origin/main"`, `"refs/tags/v1.0.0"`.
    public let fullName: String
    /// Display name, e.g. `"main"`, `"origin/main"`, `"v1.0.0"`.
    public let name: String
    public let kind: Kind
    /// Commit hash the ref points to (peeled to the underlying commit for annotated tags).
    public let commitHash: String
    /// `true` when this local branch is currently checked out (`HEAD`).
    public let isHead: Bool
    /// Last commit or tagger date, used for ordering.
    public let date: Date?

    public var id: String {
        fullName
    }

    public init(
        fullName: String,
        name: String,
        kind: Kind,
        commitHash: String,
        isHead: Bool = false,
        date: Date? = nil
    ) {
        self.fullName = fullName
        self.name = name
        self.kind = kind
        self.commitHash = commitHash
        self.isHead = isHead
        self.date = date
    }
}

/// Every ref in a repository plus where `HEAD` points.
public struct GraphRefs: Sendable, Equatable {
    public let refs: [GraphRef]
    /// Commit hash `HEAD` points to, or `nil` in an empty (unborn) repository.
    public let headCommit: String?
    /// Full ref name of the checked-out branch (e.g. `"refs/heads/main"`), or `nil` when detached or unborn.
    public let headBranch: String?

    public init(refs: [GraphRef], headCommit: String?, headBranch: String?) {
        self.refs = refs
        self.headCommit = headCommit
        self.headBranch = headBranch
    }

    /// Refs grouped by commit hash for fast badge lookup on graph rows.
    public var byCommit: [String: [GraphRef]] {
        Dictionary(grouping: refs, by: \.commitHash)
    }
}

/// Parses `git for-each-ref` into `GraphRef` entries with annotated tags peeled to their commit.
public enum GraphRefParser {
    static let fieldSeparator = "\u{1F}"
    static let recordSeparator = "\u{1E}"
    /// refname, objecttype, objectname, peeled objecttype, peeled objectname, HEAD marker, symref, creatordate (unix).
    static let format =
        "%(refname)%1f%(objecttype)%1f%(objectname)%1f%(*objecttype)%1f"
            + "%(*objectname)%1f%(HEAD)%1f%(symref)%1f%(creatordate:unix)%1e"

    public static func parse(_ output: String) -> [GraphRef] {
        var locals: [GraphRef] = []
        var remotes: [GraphRef] = []
        var tags: [GraphRef] = []

        for record in output.components(separatedBy: recordSeparator) {
            guard let ref = parseRecord(record) else { continue }
            switch ref.kind {
            case .localBranch: locals.append(ref)
            case .remoteBranch: remotes.append(ref)
            case .tag: tags.append(ref)
            }
        }
        return locals + remotes + tags
    }

    private static func parseRecord(_ record: String) -> GraphRef? {
        let fields = record.trimmingCharacters(in: .newlines).components(separatedBy: fieldSeparator)
        guard fields.count == 8, fields[6].isEmpty else { return nil }
        let fullName = fields[0]
        guard let commitHash = resolvedCommitHash(
            objectType: fields[1],
            objectName: fields[2],
            peeledType: fields[3],
            peeledName: fields[4]
        ) else { return nil }
        let isHead = fields[5] == "*"
        let date = TimeInterval(fields[7]).map { Date(timeIntervalSince1970: $0) }
        return makeRef(fullName: fullName, commitHash: commitHash, isHead: isHead, date: date)
    }

    private static func resolvedCommitHash(
        objectType: String,
        objectName: String,
        peeledType: String,
        peeledName: String
    ) -> String? {
        if !peeledName.isEmpty {
            return peeledType == "commit" ? peeledName : nil
        }
        return objectType == "commit" && !objectName.isEmpty ? objectName : nil
    }

    private static func makeRef(fullName: String, commitHash: String, isHead: Bool, date: Date?) -> GraphRef? {
        if fullName.hasPrefix("refs/heads/") {
            let name = String(fullName.dropFirst("refs/heads/".count))
            guard !name.isEmpty else { return nil }
            return GraphRef(
                fullName: fullName,
                name: name,
                kind: .localBranch,
                commitHash: commitHash,
                isHead: isHead,
                date: date
            )
        }
        if fullName.hasPrefix("refs/remotes/") {
            let full = String(fullName.dropFirst("refs/remotes/".count))
            guard let slash = full.firstIndex(of: "/") else { return nil }
            let remote = String(full[..<slash])
            let shortName = String(full[full.index(after: slash)...])
            guard !remote.isEmpty, !shortName.isEmpty, shortName != "HEAD" else { return nil }
            return GraphRef(
                fullName: fullName,
                name: full,
                kind: .remoteBranch(remote: remote, shortName: shortName),
                commitHash: commitHash,
                date: date
            )
        }
        if fullName.hasPrefix("refs/tags/") {
            let name = String(fullName.dropFirst("refs/tags/".count))
            guard !name.isEmpty else { return nil }
            return GraphRef(fullName: fullName, name: name, kind: .tag, commitHash: commitHash, date: date)
        }
        return nil
    }
}

/// Parses NUL-separated commit records emitted by `git log -z --format=<GraphCommitParser.format>`.
public enum GraphCommitParser {
    /// hash, short hash, subject, author name, author email, author unix timestamp, parents.
    /// Combined with `-z`, git appends a trailing NUL after each record (7 NUL-terminated fields per commit).
    static let format = "%H%x00%h%x00%s%x00%an%x00%ae%x00%at%x00%P"
    static let fieldCount = 7

    public static func parse(_ data: Data) -> [Commit] {
        var buffer = data
        var pendingFields: [String] = []
        return drain(from: &buffer, pendingFields: &pendingFields, limit: Int.max)
    }

    static func drain(from buffer: inout Data, pendingFields: inout [String], limit: Int) -> [Commit] {
        var commits: [Commit] = []
        var scanStart = buffer.startIndex

        while commits.count < limit, let nulIndex = buffer[scanStart...].firstIndex(of: 0) {
            let field = String(decoding: buffer[scanStart ..< nulIndex], as: UTF8.self)
            pendingFields.append(field)
            scanStart = buffer.index(after: nulIndex)

            if pendingFields.count == fieldCount {
                if let commit = makeCommit(from: pendingFields) {
                    commits.append(commit)
                }
                pendingFields.removeAll(keepingCapacity: true)
            }
        }

        if scanStart > buffer.startIndex {
            buffer.removeSubrange(buffer.startIndex ..< scanStart)
        }
        return commits
    }

    private static func makeCommit(from fields: [String]) -> Commit? {
        guard fields.count == fieldCount, !fields[0].isEmpty else { return nil }
        let timestamp = TimeInterval(fields[5]) ?? 0
        let parents = fields[6].isEmpty ? [] : fields[6].split(separator: " ").map(String.init)
        return Commit(
            hash: fields[0],
            shortHash: fields[1],
            subject: fields[2],
            authorName: fields[3],
            authorEmail: fields[4],
            date: Date(timeIntervalSince1970: timestamp),
            isPushed: true,
            parents: parents
        )
    }
}

/// Streams commits in topological order from a single long-lived `git log` process, one page at a time.
///
/// Between `nextPage(limit:)` calls nobody reads from stdout, so OS pipe backpressure suspends `git`
/// at 0% CPU until the next page is requested. Calling `cancel()` (or letting the stream deallocate)
/// terminates the process off the calling thread.
public final class GraphLogStream: @unchecked Sendable {
    private let stateQueue = DispatchQueue(label: "io.github.yulianggoh.hoot.graph-log-stream")
    private let process: Process?
    private let stdoutHandle: FileHandle?
    private let stderrHandle: FileHandle?
    private let arguments: [String]

    private let cancelLock = NSLock()
    private var cancelled = false
    private var started = false
    private var finished = false
    private var buffer = Data()
    private var pendingFields: [String] = []
    private var queuedCommits: [Commit] = []
    private var stderrData = Data()

    /// Creates an already-exhausted empty stream (for example when no refs are selected).
    public static func empty() -> GraphLogStream {
        GraphLogStream()
    }

    private init() {
        process = nil
        stdoutHandle = nil
        stderrHandle = nil
        arguments = []
        finished = true
    }

    init(runner: GitRunner, directory: URL, arguments: [String]) throws {
        let process = Process()
        process.executableURL = runner.executableURL
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.environment = runner.environment(readOnly: true)

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice

        self.process = process
        stdoutHandle = stdoutPipe.fileHandleForReading
        stderrHandle = stderrPipe.fileHandleForReading
        self.arguments = arguments

        do {
            try process.run()
            started = true
        } catch {
            throw GitError(kind: .unknown, command: arguments, output: error.localizedDescription)
        }

        // Drain stderr asynchronously so a noisy warning can't fill the buffer and stall stdout.
        let stderrRead = stderrPipe.fileHandleForReading
        let queue = stateQueue
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let data = stderrRead.readDataToEndOfFile()
            queue.async { [weak self] in
                self?.stderrData = data
            }
        }
    }

    deinit {
        cancel()
    }

    /// Reads up to `limit` commits from the open stream. Returns an empty array once all commits are read.
    public func nextPage(limit: Int = 500) async throws -> [Commit] {
        guard limit > 0 else { return [] }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                stateQueue.async { [self] in
                    continuation.resume(with: Result { try readNextPageSync(limit: limit) })
                }
            }
        } onCancel: { [weak self] in
            self?.cancel()
        }
    }

    /// Stops the underlying `git log` process and releases its pipes. Safe to call more than once.
    public func cancel() {
        let shouldTerminate = cancelLock.withLock { () -> Bool in
            guard !cancelled else { return false }
            cancelled = true
            return true
        }
        guard shouldTerminate, let process else { return }

        // Sending SIGTERM is non-blocking and wakes any pending read on `stateQueue` with EOF.
        // Wait for exit off the caller's thread (teardown can take ~60 ms on 90k commits).
        if process.isRunning {
            process.terminate()
        }
        DispatchQueue.global(qos: .utility).async {
            process.waitUntilExit()
        }
    }

    private var isCancelled: Bool {
        cancelLock.withLock { cancelled }
    }

    private func readNextPageSync(limit: Int) throws -> [Commit] {
        guard !isCancelled else { throw CancellationError() }
        if finished {
            return drainQueued(limit: limit)
        }
        guard let stdoutHandle, let process else {
            finished = true
            return []
        }

        var page = drainQueued(limit: limit)
        while page.count < limit {
            let chunk = try readChunk(from: stdoutHandle)
            if chunk.isEmpty {
                try finishAtEOF(process: process)
                break
            }
            buffer.append(chunk)
            let needed = limit - page.count
            let parsed = GraphCommitParser.drain(from: &buffer, pendingFields: &pendingFields, limit: Int.max)
            page.append(contentsOf: parsed.prefix(needed))
            if parsed.count > needed {
                queuedCommits.append(contentsOf: parsed.dropFirst(needed))
            }
        }
        return page
    }

    private func readChunk(from handle: FileHandle) throws -> Data {
        guard !isCancelled else { throw CancellationError() }
        do {
            return try handle.read(upToCount: 65536) ?? Data()
        } catch {
            if isCancelled {
                throw CancellationError()
            }
            finished = true
            throw GitError(kind: .unknown, command: arguments, output: error.localizedDescription)
        }
    }

    private func finishAtEOF(process: Process) throws {
        finished = true
        try? stdoutHandle?.close()
        process.waitUntilExit()
        guard !isCancelled else { throw CancellationError() }
        guard process.terminationStatus != 0 else { return }
        let stderr = String(decoding: stderrData, as: UTF8.self)
        if stderr.lowercased().contains("does not have any commits yet") {
            return
        }
        throw GitError(
            kind: GitErrorClassifier.classify(output: stderr),
            command: arguments,
            exitCode: process.terminationStatus,
            output: stderr
        )
    }

    private func drainQueued(limit: Int) -> [Commit] {
        guard !queuedCommits.isEmpty else { return [] }
        let count = min(limit, queuedCommits.count)
        let batch = Array(queuedCommits.prefix(count))
        queuedCommits.removeFirst(count)
        return batch
    }
}
