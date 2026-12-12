import Foundation
import HootCore
import HootFeatures

extension AppDelegate {
    // MARK: - Commit message suggestions (Phase 23)

    /// Who writes suggestions, from Settings → Commit Messages. Demo runs never use Apple's model,
    /// the Keychain or the network; `-HootDemoCommitMessages ready|slow|failing` answers from fixtures.
    func makeCommitMessages() -> CommitMessageService {
        #if DEBUG
            if UserDefaults.standard.string(forKey: "HootDemo") != nil {
                let mode = UserDefaults.standard.string(forKey: "HootDemoCommitMessages")
                    .flatMap(DemoCommitMessages.Mode.init(rawValue:))
                return DemoCommitMessages.service(mode: mode, chosen: settings.commitMessageProvider)
            }
        #endif
        return CommitMessageService(kind: settings.effectiveCommitMessageProvider())
    }

    /// Settings → Commit Messages changed: the next suggestion uses the new provider.
    func commitMessagesChanged() {
        guard let service = popoverModel?.commitMessages else { return }
        #if DEBUG
            if UserDefaults.standard.string(forKey: "HootDemo") != nil {
                service.kind = settings.commitMessageProvider ?? service.kind
                return
            }
        #endif
        service.kind = settings.effectiveCommitMessageProvider()
    }
}
