import Foundation

/// What `ssh -T git@<host>` says about an account's host: whether Git over SSH works from this Mac.
public enum SSHStatus: Sendable, Equatable {
    /// A key was accepted. The login when the host names it ("Hi octocat!", "Welcome to GitLab, @octocat!").
    case authenticated(String?)
    /// The host answered but took none of the keys offered.
    case noKeyAccepted
    /// The host's key isn't in `known_hosts` yet, so SSH (never prompting) stops.
    case hostKeyUnknown
    /// The host's key differs from the one in `known_hosts`.
    case hostKeyChanged
    /// No answer: offline, DNS, a firewall, or no SSH on port 22.
    case unreachable
    /// Anything else, with SSH's last line.
    case failed(String)

    public var isAuthenticated: Bool {
        if case .authenticated = self {
            true
        } else {
            false
        }
    }

    /// Reads SSH's combined output. `nil` output means it was stopped after its time limit.
    public static func parse(_ output: ToolOutput?) -> SSHStatus {
        guard let output else { return .unreachable }
        let text = output.output
        if let login = match(#"Hi ([^\s!]+)! You've successfully authenticated"#, in: text) {
            // A deploy key answers "Hi owner/repo!".
            return .authenticated(login.contains("/") ? nil : login)
        }
        if let login = match(#"Welcome to GitLab, @([^\s!]+)!"#, in: text) {
            return .authenticated(login)
        }
        if text.localizedCaseInsensitiveContains("successfully authenticated") {
            return .authenticated(nil)
        }
        if text.contains("REMOTE HOST IDENTIFICATION HAS CHANGED") {
            return .hostKeyChanged
        }
        if text.contains("Host key verification failed") || text.contains("No ED25519 host key is known")
            || text.contains("No RSA host key is known") || text.contains("host key is known for")
        {
            return .hostKeyUnknown
        }
        if text.contains("Permission denied") || text.contains("Too many authentication failures") {
            return .noKeyAccepted
        }
        let unreachable = [
            "Could not resolve hostname", "Connection timed out", "Operation timed out", "Connection refused",
            "Network is unreachable", "No route to host", "Connection closed by remote host",
        ]
        if unreachable.contains(where: text.contains) {
            return .unreachable
        }
        if output.status == 0 {
            return .authenticated(nil)
        }
        let last = text.split(whereSeparator: \.isNewline).last.map(String.init) ?? "ssh exited with \(output.status)."
        return .failed(last.trimmingCharacters(in: .whitespaces))
    }

    private static func match(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let found = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(found.range(at: 1), in: text)
        else { return nil }
        return String(text[range])
    }
}

/// A tool's exit status and its standard output and error, together.
public struct ToolOutput: Sendable, Equatable {
    public var status: Int32
    public var output: String

    public init(status: Int32, output: String) {
        self.status = status
        self.output = output
    }
}

/// Runs a command-line tool, never with a terminal, and stops it after a time limit.
public enum ToolRunner {
    /// Runs a tool with extra environment variables; `nil` when it can't start or takes too long.
    public typealias Run = @Sendable (_ tool: URL, _ arguments: [String], _ environment: [String: String]) async -> ToolOutput?

    public static func run(timeout: TimeInterval) -> Run {
        { tool, arguments, extra in
            await withCheckedContinuation { continuation in
                let process = Process()
                process.executableURL = tool
                process.arguments = arguments
                process.environment = ProcessInfo.processInfo.environment.merging(extra) { $1 }
                let output = Pipe()
                process.standardOutput = output
                process.standardError = output
                process.standardInput = FileHandle.nullDevice
                let once = Once(continuation)
                process.terminationHandler = { process in
                    let data = output.fileHandleForReading.readDataToEndOfFile()
                    once.resume(ToolOutput(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self)))
                }
                do {
                    try process.run()
                } catch {
                    once.resume(nil)
                    return
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                    if process.isRunning {
                        process.terminate()
                    }
                    once.resume(nil)
                }
            }
        }
    }

    /// Resumes a continuation once, whichever of exit and timeout comes first.
    private final class Once: @unchecked Sendable {
        // @unchecked: guarded by `lock`.
        private let lock = NSLock()
        private var continuation: CheckedContinuation<ToolOutput?, Never>?

        init(_ continuation: CheckedContinuation<ToolOutput?, Never>) {
            self.continuation = continuation
        }

        func resume(_ value: ToolOutput?) {
            let pending = lock.withLock {
                defer { continuation = nil }
                return continuation
            }
            pending?.resume(returning: value)
        }
    }
}
