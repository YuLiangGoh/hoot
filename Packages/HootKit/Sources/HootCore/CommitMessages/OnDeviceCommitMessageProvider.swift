import Foundation
#if canImport(FoundationModels)
    import FoundationModels
#endif

/// Apple's on-device model (Foundation Models, macOS 26 with Apple Intelligence). Private and free;
/// Hoot still supports macOS 15, so everything here checks the system first.
///
/// Spike (2026-12-12, macOS 27 on Apple silicon): an 8,192-token context; a suggestion in about
/// 2.5 s. Guided generation (a subject and a body) kept the repository's Conventional Commits style
/// where free text drifted and quoted code.
public struct OnDeviceCommitMessageProvider: CommitMessageProvider {
    public init() {}

    /// About 4,000 tokens of diff, leaving room in the 8,192-token context for the rest.
    public var byteBudget: Int {
        12000
    }

    /// `nil` when the model can be used now.
    public static func unavailability() -> OnDeviceUnavailability? {
        #if canImport(FoundationModels)
            if #available(macOS 26, *) {
                switch SystemLanguageModel.default.availability {
                case .available: return nil
                case .unavailable(.deviceNotEligible): return .notSupported
                case .unavailable(.appleIntelligenceNotEnabled): return .appleIntelligenceOff
                case .unavailable: return .modelNotReady
                }
            }
        #endif
        return .notSupported
    }

    public func suggest(_ prompt: CommitMessagePrompt) async throws(CommitMessageError) -> CommitMessageSuggestion {
        if let reason = Self.unavailability() {
            throw .unavailable(reason)
        }
        #if canImport(FoundationModels)
            if #available(macOS 26, *) {
                return try await generate(prompt)
            }
        #endif
        throw .unavailable(.notSupported)
    }
}

#if canImport(FoundationModels)
    @available(macOS 26, *)
    @Generable
    struct GeneratedCommitMessage {
        @Guide(description: "The subject line: imperative mood, at most 72 characters, in the repository's style")
        var subject: String
        @Guide(description: "One to three short sentences on what changed and why, or empty when the subject says enough")
        var body: String
    }

    @available(macOS 26, *)
    extension OnDeviceCommitMessageProvider {
        func generate(_ prompt: CommitMessagePrompt) async throws(CommitMessageError) -> CommitMessageSuggestion {
            let session = LanguageModelSession(instructions: prompt.instructions)
            do {
                let response = try await session.respond(
                    to: prompt.prompt,
                    generating: GeneratedCommitMessage.self,
                    options: GenerationOptions(temperature: 0.2)
                )
                let suggestion = CommitMessageSuggestion(subject: response.content.subject, body: response.content.body)
                guard !suggestion.subject.isEmpty
                else { throw CommitMessageError.unexpected("The model wrote an empty subject.") }
                return suggestion
            } catch let error as CommitMessageError {
                throw error
            } catch is CancellationError {
                throw .cancelled
            } catch let error as LanguageModelSession.GenerationError {
                switch error {
                case .exceededContextWindowSize: throw .tooLarge
                case .guardrailViolation, .refusal: throw .refused
                case .assetsUnavailable: throw .unavailable(.modelNotReady)
                case .rateLimited, .concurrentRequests: throw .serviceBusy
                default: throw .unexpected(error.localizedDescription)
                }
            } catch {
                throw .unexpected(error.localizedDescription)
            }
        }
    }
#endif
