import Foundation
import HootGit

/// What Hoot found out about the local Git installation at launch.
///
/// Phase 0 (Spike B) shows this in the popover footer, so launching the app from
/// Finder or at login proves which `git` a GUI process actually gets.
public struct GitEnvironment: Sendable, Equatable {
    public enum Status: Sendable, Equatable {
        case available(path: String, version: String)
        case notFound
        case failed(path: String, message: String)
    }

    public let status: Status

    public var summary: String {
        switch status {
        case let .available(path, version): "\(version) · \(path)"
        case .notFound: "Git not found"
        case let .failed(path, message): "\(path): \(message)"
        }
    }

    public static func detect(preferredPath: String? = nil) async -> GitEnvironment {
        guard let runner = GitRunner(preferredPath: preferredPath) else {
            return GitEnvironment(status: .notFound)
        }
        return await detect(using: runner)
    }

    public static func detect(using runner: GitRunner) async -> GitEnvironment {
        let path = runner.executableURL.path
        do {
            let result = try await runner.run(["--version"], timeout: .seconds(5))
            guard result.succeeded else {
                return GitEnvironment(status: .failed(path: path, message: result.stderr.trimmed))
            }
            return GitEnvironment(status: .available(path: path, version: result.output.trimmed))
        } catch {
            return GitEnvironment(status: .failed(path: path, message: String(describing: error)))
        }
    }
}

extension String {
    var trimmed: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
