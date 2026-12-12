import Foundation
import HootCore
import HootGit

/// Suggest Message in a repository's commit field (Phase 23).
public enum SuggestionState: Equatable, Sendable {
    case running
    /// The field holds `message`; ⌘Z puts back `previous` while it's unchanged.
    case suggested(previous: String, message: String, secretCount: Int)
    case failed(CommitMessageError)
}

/// Words for a suggestion that couldn't be made: what happened, why, and what next.
public struct SuggestionFailureCopy: Equatable, Sendable {
    public var title: String
    public var message: String
    public var details: String?
    /// Offers Open Settings, at Commit Messages.
    public var opensSettings: Bool
}

public extension PopoverModel {
    /// Whether the commit field shows Suggest Message: a provider is chosen in Settings.
    var showsSuggestMessage: Bool {
        commitMessages.map { $0.kind != .off } ?? false
    }

    func suggestion(_ id: UUID) -> SuggestionState? {
        suggestions[id]
    }

    /// Why Suggest Message is disabled, shown as its tooltip; `nil` when it can run.
    func suggestBlocker(_ item: RepoItem) -> String? {
        if suggestions[item.id] == .running {
            return nil
        }
        if !canStart(item) {
            return CommitBlocker.busy.hint
        }
        if selectedChanges(item).isEmpty {
            return "Select at least one file to get a suggestion."
        }
        return nil
    }

    /// ⌥⌘M, wherever focus is in the popover: the expanded repository's Changes tab.
    func suggestMessageFromShortcut() {
        guard let id = expandedID, draft(id).tab == .changes, let item = item(id), showsSuggestMessage else { return }
        if suggestions[id] == .running {
            cancelSuggestion(id)
        } else if suggestBlocker(item) == nil {
            suggestMessage(id)
        }
    }

    /// Writes a message for the selected files and puts it in the field. Never commits or pushes.
    func suggestMessage(_ id: UUID) {
        guard let service = commitMessages, let store, let item = item(id), suggestBlocker(item) == nil,
              suggestions[id] != .running else { return }
        let changes = selectedChanges(item)
        suggestions[id] = .running
        suggestionTasks[id]?.cancel()
        suggestionTasks[id] = Task {
            let state: SuggestionState
            do throws(CommitMessageError) {
                let provider = try await service.provider()
                let input: CommitMessageInput
                do throws(GitError) {
                    input = try await store.commitMessageInput(id, changes: changes, byteBudget: provider.byteBudget)
                } catch {
                    throw error.kind == .cancelled ? .cancelled : .unexpected(error.technicalDetails)
                }
                try Task.checkCancellation(or: .cancelled)
                let prompt = try CommitMessagePrompt.build(input)
                let suggestion = try await provider.suggest(prompt)
                try Task.checkCancellation(or: .cancelled)
                // Whatever was typed meanwhile is what ⌘Z gives back.
                let previous = draft(id).message
                setMessage(suggestion.message, for: id)
                state = .suggested(previous: previous, message: suggestion.message, secretCount: prompt.secretCount)
            } catch .cancelled {
                if suggestions[id] == .running {
                    suggestions[id] = nil
                }
                return
            } catch {
                state = .failed(error)
            }
            guard !Task.isCancelled else { return }
            suggestions[id] = state
            suggestionTasks[id] = nil
        }
    }

    func cancelSuggestion(_ id: UUID) {
        suggestionTasks[id]?.cancel()
        suggestionTasks[id] = nil
        if suggestions[id] == .running {
            suggestions[id] = nil
        }
    }

    /// ⌘Z right after a suggestion, before the field is edited.
    func canUndoSuggestion(_ id: UUID) -> Bool {
        if case let .suggested(_, message, _) = suggestions[id] {
            return draft(id).message == message
        }
        return false
    }

    /// Puts back what the field held before the suggestion.
    @discardableResult
    func undoSuggestion(_ id: UUID) -> Bool {
        guard canUndoSuggestion(id), case let .suggested(previous, _, _) = suggestions[id] else { return false }
        setMessage(previous, for: id)
        suggestions[id] = nil
        return true
    }

    func dismissSuggestionFailure(_ id: UUID) {
        if case .failed = suggestions[id] {
            suggestions[id] = nil
        }
    }

    func openCommitMessageSettings() {
        host?.openSettings(showing: .commitMessages)
    }

    /// The note under the field after a suggestion that left secrets out.
    static func secretNote(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        return count == 1
            ? "1 selected file looks like a secret, so it wasn’t sent."
            : "\(count) selected files look like secrets, so they weren’t sent."
    }

    nonisolated static func failureCopy(_ error: CommitMessageError) -> SuggestionFailureCopy? {
        func copy(
            _ title: String,
            _ message: String,
            details: String? = nil,
            opensSettings: Bool = false
        ) -> SuggestionFailureCopy {
            SuggestionFailureCopy(title: title, message: message, details: details, opensSettings: opensSettings)
        }
        switch error {
        case .cancelled:
            return nil
        case let .unavailable(reason):
            return unavailableCopy(reason)
        case .noKey:
            return copy("No Claude API key", "Add your key in Settings → Commit Messages, then try again.", opensSettings: true)
        case .keyRejected:
            return copy(
                "Claude rejected the API key",
                "The key may be mistyped or revoked. Check it in Settings → Commit Messages.",
                opensSettings: true
            )
        case .rateLimited, .serviceBusy, .network:
            return serviceCopy(error)
        case .tooLarge:
            return copy("Too many changes for a suggestion", "Select fewer files to get a suggestion.")
        case .nothingToSend:
            return copy(
                "Nothing was sent",
                "Every selected file looks like a secret, so there’s nothing to suggest a message from."
            )
        case .refused:
            return copy("No suggestion for these changes", "The model declined to write one. Write the message yourself.")
        case let .unexpected(details):
            return copy("Couldn’t get a suggestion", "The reply couldn’t be used. Try again.", details: details)
        }
    }

    /// The service couldn't answer: rate limits, overload, the network.
    nonisolated static func serviceCopy(_ error: CommitMessageError) -> SuggestionFailureCopy? {
        switch error {
        case .rateLimited:
            SuggestionFailureCopy(
                title: "Claude’s rate limit was reached",
                message: "The account sent too many requests or reached its spend limit. Try again later.",
                opensSettings: false
            )
        case .serviceBusy:
            SuggestionFailureCopy(
                title: "The model is busy",
                message: "It couldn’t take the request right now. Try again in a moment.",
                opensSettings: false
            )
        case let .network(details):
            SuggestionFailureCopy(
                title: "Couldn’t reach Claude",
                message: "Check the internet connection, then try again.",
                details: details,
                opensSettings: false
            )
        default:
            nil
        }
    }

    /// Apple's on-device model can't be used: why, and what to do instead.
    nonisolated static func unavailableCopy(_ reason: OnDeviceUnavailability) -> SuggestionFailureCopy {
        switch reason {
        case .notSupported:
            SuggestionFailureCopy(
                title: "Suggestions on this Mac need Apple Intelligence",
                message: "Apple’s on-device model needs macOS 26 on a Mac with Apple Intelligence. "
                    + "Choose Claude in Settings to use your own API key instead.",
                opensSettings: true
            )
        case .appleIntelligenceOff:
            SuggestionFailureCopy(
                title: "Apple Intelligence is off",
                message: "Turn it on in System Settings → Apple Intelligence & Siri, then try again.",
                opensSettings: false
            )
        case .modelNotReady:
            SuggestionFailureCopy(
                title: "The on-device model isn’t ready",
                message: "macOS may still be downloading it. Try again in a few minutes.",
                opensSettings: false
            )
        }
    }
}

private extension Task where Success == Never, Failure == Never {
    static func checkCancellation(or error: CommitMessageError) throws(CommitMessageError) {
        if isCancelled {
            throw error
        }
    }
}
