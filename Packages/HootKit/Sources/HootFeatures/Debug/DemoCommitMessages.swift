#if DEBUG
    import Foundation
    import HootCore

    /// Commit message suggestions for demo runs (Phase 23), with `-HootDemoCommitMessages <mode>`:
    /// `ready` (a suggestion after a moment), `slow` (time to press Cancel) or `failing` (Claude
    /// rejects the key). Never uses Apple's model, the Keychain or the network.
    public enum DemoCommitMessages {
        public enum Mode: String, Sendable {
            case ready, slow, failing
        }

        /// A service for a demo run. Without a mode, suggestions are off unless chosen in Settings.
        @MainActor
        public static func service(mode: Mode?, chosen: CommitMessageProviderKind?) -> CommitMessageService {
            let provider = Provider(mode: mode ?? .ready)
            return CommitMessageService(
                kind: mode != nil ? .onDevice : chosen ?? .off,
                keys: InMemoryTokenStore(),
                onDevice: provider,
                makeClaude: { _ in provider },
                testClaudeKey: { _ throws(CommitMessageError) in
                    if mode == .failing {
                        throw .keyRejected
                    }
                }
            )
        }

        /// Writes "Update <first file>" from the prompt itself, so what was built is what's answered.
        struct Provider: CommitMessageProvider {
            let mode: Mode

            var byteBudget: Int {
                12000
            }

            func suggest(_ prompt: CommitMessagePrompt) async throws(CommitMessageError) -> CommitMessageSuggestion {
                do {
                    try await Task.sleep(for: mode == .slow ? .seconds(30) : .milliseconds(600))
                } catch {
                    throw .cancelled
                }
                if mode == .failing {
                    throw .keyRejected
                }
                let list = prompt.prompt.components(separatedBy: "Files in this commit:\n").last ?? ""
                let files = list.split(separator: "\n").prefix { $0.hasPrefix("- ") }
                let first = files.first.flatMap { $0.split(separator: " ").dropFirst(2).first }.map(String.init) ?? "files"
                let name = (first as NSString).lastPathComponent
                return CommitMessageSuggestion(
                    subject: "Update \(name)",
                    body: files.count > 1 ? "Touches \(files.count) files." : ""
                )
            }
        }
    }
#endif
