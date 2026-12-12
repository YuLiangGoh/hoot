import Darwin
import Foundation

/// The outcome of one `git` invocation.
public struct GitResult: Sendable, Equatable {
    public let exitCode: Int32
    public let stdout: Data
    public let stderr: String
    public let duration: Duration

    public var succeeded: Bool {
        exitCode == 0
    }

    public var output: String {
        String(decoding: stdout, as: UTF8.self)
    }
}

public enum GitRunnerError: Error, Equatable, Sendable {
    case gitNotFound
    case launchFailed(String)
    case timedOut(after: Duration, stderr: String)
    case cancelled
}

/// Runs the `git` CLI as a child process.
///
/// Every call:
/// - never waits for a person: no password prompts (`GIT_TERMINAL_PROMPT=0`, SSH `BatchMode`)
///   and no editor (`GIT_EDITOR=:`), so a merge commit during pull can't hang;
/// - parses in a stable locale: `LC_ALL=C`;
/// - has a timeout, and terminates git and its children (e.g. `ssh`) if it is exceeded
///   or the task is cancelled.
public struct GitRunner: Sendable {
    public let executableURL: URL
    public let baseEnvironment: [String: String]

    public init(executableURL: URL, baseEnvironment: [String: String] = ProcessInfo.processInfo.environment) {
        self.executableURL = executableURL
        self.baseEnvironment = baseEnvironment
    }

    /// Creates a runner using `GitLocator`, or returns `nil` when git is not installed.
    public init?(preferredPath: String? = nil) {
        guard let url = GitLocator.locate(preferredPath: preferredPath) else { return nil }
        self.init(executableURL: url)
    }

    /// The environment git runs with.
    ///
    /// - Parameters:
    ///   - readOnly: Sets `GIT_OPTIONAL_LOCKS=0` so background status polling
    ///     does not take `index.lock` while the user runs git in a terminal.
    ///   - setSSHCommand: Sets an ssh command that fails fast instead of prompting. Pass `false`
    ///     when the repository configures its own `core.sshCommand`, because the environment
    ///     variable would silently replace it.
    public func environment(readOnly: Bool, setSSHCommand: Bool = true) -> [String: String] {
        var env = baseEnvironment
        env["LC_ALL"] = "C"
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_EDITOR"] = ":"
        env["GIT_SEQUENCE_EDITOR"] = ":"
        env["GIT_MERGE_AUTOEDIT"] = "no"
        if setSSHCommand, env["GIT_SSH_COMMAND"] == nil {
            env["GIT_SSH_COMMAND"] = "ssh -o BatchMode=yes -o ConnectTimeout=15"
        }
        if readOnly {
            env["GIT_OPTIONAL_LOCKS"] = "0"
        }
        return env
    }

    public func run(
        _ arguments: [String],
        in directory: URL? = nil,
        readOnly: Bool = true,
        setSSHCommand: Bool = true,
        timeout: Duration = .seconds(10)
    ) async throws -> GitResult {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        process.environment = environment(readOnly: readOnly, setSSHCommand: setSSHCommand)
        if let directory {
            process.currentDirectoryURL = directory
        }
        let handle = ProcessHandle(process)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<GitResult, Error>) in
                // Blocking pipe reads must not run on Swift's cooperative thread pool.
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result { try handle.runToCompletion(timeout: timeout) })
                }
            }
        } onCancel: {
            handle.terminate(reason: .cancelled)
        }
    }
}

// MARK: - Internals

/// Lets the timeout timer and task cancellation terminate the process safely from other threads.
private final class ProcessHandle: @unchecked Sendable {
    enum Reason { case timeout, cancelled }

    private let process: Process
    private let lock = NSLock()
    private var started = false
    private var reason: Reason?

    init(_ process: Process) {
        self.process = process
    }

    var terminationReason: Reason? {
        lock.withLock { reason }
    }

    /// Launches git, drains its output, and waits for it to exit. Blocks the calling thread.
    func runToCompletion(timeout: Duration) throws -> GitResult {
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice

        let start = ContinuousClock.now
        do {
            try self.start()
        } catch let error as GitRunnerError {
            throw error
        } catch {
            throw GitRunnerError.launchFailed(error.localizedDescription)
        }

        let timer = DispatchWorkItem { [self] in terminate(reason: .timeout) }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout.timeInterval, execute: timer)
        defer { timer.cancel() }

        // Drain both pipes at the same time so a full stderr buffer can't block stdout.
        // `terminate` also kills git's children, which may hold the pipes open.
        let stdout = PipeReader(stdoutPipe.fileHandleForReading)
        let stderrReader = PipeReader(stderrPipe.fileHandleForReading)
        process.waitUntilExit()
        // Git has exited, so all it wrote is in the pipes. A child it left in the background (such as
        // auto-maintenance after a commit) can hold them open for much longer: don't wait for that.
        let drained = DispatchTime.now() + Self.drainGrace
        stdout.wait(until: drained)
        stderrReader.wait(until: drained)
        let stderrData = stderrReader.data

        let stderr = String(decoding: stderrData, as: UTF8.self)
        switch terminationReason {
        case .timeout:
            throw GitRunnerError.timedOut(after: timeout, stderr: stderr)
        case .cancelled:
            throw GitRunnerError.cancelled
        case nil:
            return GitResult(
                exitCode: process.terminationStatus,
                stdout: stdout.data,
                stderr: stderr,
                duration: ContinuousClock.now - start
            )
        }
    }

    private func start() throws {
        try lock.withLock {
            // Cancelled before launch: don't start at all.
            if reason != nil {
                throw GitRunnerError.cancelled
            }
            try process.run()
            started = true
        }
    }

    func terminate(reason newReason: Reason) {
        lock.withLock {
            guard reason == nil else { return }
            reason = newReason
            if started, process.isRunning {
                // Children first (e.g. `sh -c ssh …`): they inherit our pipes and would keep
                // the reads above waiting after git itself exits.
                for child in Self.descendants(of: process.processIdentifier) {
                    kill(child, SIGTERM)
                }
                process.terminate()
            }
        }
    }
}

extension ProcessHandle {
    /// All descendant process IDs, deepest first.
    static func descendants(of pid: pid_t) -> [pid_t] {
        let capacity = 64
        var children = [pid_t](repeating: 0, count: capacity)
        let bytes = proc_listchildpids(pid, &children, Int32(capacity * MemoryLayout<pid_t>.stride))
        guard bytes > 0 else { return [] }
        // proc_listchildpids returns a count of PIDs on macOS, despite the buffer size being in bytes.
        let count = min(Int(bytes), capacity)
        return children.prefix(count).filter { $0 > 0 }.flatMap { descendants(of: $0) + [$0] }
    }
}

extension ProcessHandle {
    /// How long to keep reading after git exits, for what's still in the pipes.
    static let drainGrace: DispatchTimeInterval = .seconds(2)
}

/// Reads a pipe to its end on a background thread, keeping what it has read so far.
private final class PipeReader: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()
    private let done = DispatchSemaphore(value: 0)

    init(_ handle: FileHandle) {
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            // read(2) returns what's there now; FileHandle's reads wait to fill their buffer or for the end.
            var chunk = [UInt8](repeating: 0, count: 65536)
            while true {
                let count = Darwin.read(handle.fileDescriptor, &chunk, chunk.count)
                if count > 0 {
                    lock.withLock { buffer.append(contentsOf: chunk[..<count]) }
                } else if count < 0, errno == EINTR {
                    continue
                } else {
                    break
                }
            }
            done.signal()
        }
    }

    /// Waits for the end of the pipe, or until `deadline`, whichever comes first.
    func wait(until deadline: DispatchTime) {
        if done.wait(timeout: deadline) == .success {
            done.signal() // a later wait returns at once
        }
    }

    var data: Data {
        lock.withLock { buffer }
    }
}

extension Duration {
    var timeInterval: TimeInterval {
        let (seconds, attoseconds) = components
        return TimeInterval(seconds) + TimeInterval(attoseconds) / 1e18
    }
}
