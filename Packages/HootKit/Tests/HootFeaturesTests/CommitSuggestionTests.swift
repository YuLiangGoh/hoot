import Foundation
import HootCore
@testable import HootFeatures
import HootGit
import HootTestSupport
import XCTest

/// Suggest Message in the Changes tab (Phase 23), on real repositories with the model stubbed:
/// it fills the field, ⌘Z gives back what was there, Cancel stops it, and it never commits.
@MainActor
final class CommitSuggestionTests: XCTestCase {
    private var fixture: GitFixture!

    override func setUp() async throws {
        fixture = try GitFixture()
    }

    override func tearDown() async throws {
        fixture = nil
    }

    /// Answers with `result` after `delay`, and keeps the prompts it was given.
    private final class StubProvider: CommitMessageProvider, @unchecked Sendable {
        private let lock = NSLock()
        private var _prompts: [CommitMessagePrompt] = []
        let result: Result<CommitMessageSuggestion, CommitMessageError>
        let delay: Duration

        init(_ result: Result<CommitMessageSuggestion, CommitMessageError>, delay: Duration = .zero) {
            self.result = result
            self.delay = delay
        }

        var prompts: [CommitMessagePrompt] {
            lock.withLock { _prompts }
        }

        var byteBudget: Int {
            12000
        }

        func suggest(_ prompt: CommitMessagePrompt) async throws(CommitMessageError) -> CommitMessageSuggestion {
            lock.withLock { _prompts.append(prompt) }
            do {
                try await Task.sleep(for: delay)
            } catch {
                throw .cancelled
            }
            return try result.get()
        }
    }

    private func makeModel(
        _ repo: URL,
        provider: StubProvider,
        kind: CommitMessageProviderKind = .onDevice
    ) async throws -> (PopoverModel, UUID) {
        let persistence = RepositoryPersistence(fileURL: fixture.base.appendingPathComponent("repositories.json"))
        try persistence.save([Repository(path: repo)])
        let store = RepositoryStore(runner: fixture.runner, persistence: persistence, watchesFiles: false)
        store.loadSaved()
        await store.refreshAll()
        let model = PopoverModel(store: store, launcher: .inert, footerDuration: .seconds(60))
        model.commitMessages = CommitMessageService(kind: kind, keys: InMemoryTokenStore(), onDevice: provider)
        let id = try XCTUnwrap(model.items.first).id
        model.expandedID = id
        return (model, id)
    }

    private func settle(_ model: PopoverModel, _ id: UUID) async throws {
        for _ in 0 ..< 400 where model.suggestion(id) == .running {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNotEqual(model.suggestion(id), .running, "suggestion still running")
    }

    private func item(_ model: PopoverModel, _ id: UUID) throws -> RepoItem {
        try XCTUnwrap(model.item(id))
    }

    private func repoWithChanges() async throws -> URL {
        let dir = try await fixture.makeRepo()
        try fixture.write("# repo\nInstall with make.\n", to: "README.md", in: dir)
        try fixture.write("notes\n", to: "notes.txt", in: dir)
        return dir
    }

    func testSuggestionFillsTheFieldAndUndoGivesBackWhatWasTyped() async throws {
        let dir = try await repoWithChanges()
        let provider = StubProvider(.success(CommitMessageSuggestion(
            subject: "Explain how to install",
            body: "New users asked."
        )))
        let (model, id) = try await makeModel(dir, provider: provider)
        let head = try await fixture.git(["rev-parse", "HEAD"], in: dir)
        model.setMessage("wip", for: id)

        XCTAssertTrue(model.showsSuggestMessage)
        model.suggestMessage(id)
        XCTAssertEqual(model.suggestion(id), .running)
        try await settle(model, id)

        XCTAssertEqual(model.draft(id).message, "Explain how to install\n\nNew users asked.")
        XCTAssertTrue(model.canUndoSuggestion(id))
        let after = try await fixture.git(["rev-parse", "HEAD"], in: dir)
        XCTAssertEqual(after, head, "a suggestion never commits")
        XCTAssertEqual(try item(model, id).snapshot.changedFileCount, 2)

        XCTAssertTrue(model.undoSuggestion(id))
        XCTAssertEqual(model.draft(id).message, "wip")
        XCTAssertNil(model.suggestion(id))
        XCTAssertFalse(model.undoSuggestion(id), "only once")
    }

    func testOnlyTheSelectedFilesAreSent() async throws {
        let dir = try await repoWithChanges()
        let provider = StubProvider(.success(CommitMessageSuggestion(subject: "Update README", body: "")))
        let (model, id) = try await makeModel(dir, provider: provider)
        let notes = try XCTUnwrap(item(model, id).snapshot.status?.changes.first { $0.path == "notes.txt" })
        model.setIncluded(false, notes, in: id)

        model.suggestMessage(id)
        try await settle(model, id)
        let prompt = try XCTUnwrap(provider.prompts.first).prompt
        XCTAssertTrue(prompt.contains("README.md"))
        XCTAssertFalse(prompt.contains("notes.txt"))
    }

    func testEditingTheSuggestionLeavesUndoToTheField() async throws {
        let dir = try await repoWithChanges()
        let (model, id) = try await makeModel(
            dir,
            provider: StubProvider(.success(CommitMessageSuggestion(subject: "Add notes", body: "")))
        )
        model.suggestMessage(id)
        try await settle(model, id)
        model.setMessage("Add notes and README", for: id)
        XCTAssertFalse(model.canUndoSuggestion(id))
        XCTAssertFalse(model.undoSuggestion(id))
        XCTAssertEqual(model.draft(id).message, "Add notes and README")
    }

    func testSecretsAreLeftOutAndSaidSo() async throws {
        let dir = try await repoWithChanges()
        try fixture.write("TOKEN=hush\n", to: ".env", in: dir)
        let provider = StubProvider(.success(CommitMessageSuggestion(subject: "Update docs", body: "")))
        let (model, id) = try await makeModel(dir, provider: provider)
        model.suggestMessage(id)
        try await settle(model, id)

        guard case let .suggested(_, _, secretCount) = model.suggestion(id) else {
            return XCTFail("expected a suggestion, got \(String(describing: model.suggestion(id)))")
        }
        XCTAssertEqual(secretCount, 1)
        XCTAssertEqual(PopoverModel.secretNote(secretCount), "1 selected file looks like a secret, so it wasn’t sent.")
        XCTAssertFalse(try XCTUnwrap(provider.prompts.first).prompt.contains("hush"))
    }

    func testCancelLeavesTheFieldAlone() async throws {
        let dir = try await repoWithChanges()
        let provider = StubProvider(.success(CommitMessageSuggestion(subject: "Too late", body: "")), delay: .seconds(30))
        let (model, id) = try await makeModel(dir, provider: provider)
        model.setMessage("mine", for: id)
        model.suggestMessage(id)
        for _ in 0 ..< 200 where provider.prompts.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        model.cancelSuggestion(id)
        XCTAssertNil(model.suggestion(id))
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(model.draft(id).message, "mine")
        XCTAssertNil(model.suggestion(id))
    }

    func testFailuresAreShownWithWhatToDoNext() async throws {
        let dir = try await repoWithChanges()
        let (model, id) = try await makeModel(dir, provider: StubProvider(.failure(.keyRejected)))
        model.setMessage("mine", for: id)
        model.suggestMessage(id)
        try await settle(model, id)

        XCTAssertEqual(model.suggestion(id), .failed(.keyRejected))
        XCTAssertEqual(model.draft(id).message, "mine")
        let copy = try XCTUnwrap(PopoverModel.failureCopy(.keyRejected))
        XCTAssertEqual(copy.title, "Claude rejected the API key")
        XCTAssertTrue(copy.opensSettings)
        XCTAssertEqual(PopoverModel.failureCopy(.tooLarge)?.message, "Select fewer files to get a suggestion.")
        XCTAssertNil(PopoverModel.failureCopy(.cancelled))

        model.dismissSuggestionFailure(id)
        XCTAssertNil(model.suggestion(id))
    }

    func testNothingSelectedOrOffMeansNoSuggestion() async throws {
        let dir = try await repoWithChanges()
        let provider = StubProvider(.success(CommitMessageSuggestion(subject: "x", body: "")))
        let (model, id) = try await makeModel(dir, provider: provider)
        model.setAllIncluded(false, in: id)
        XCTAssertEqual(try model.suggestBlocker(item(model, id)), "Select at least one file to get a suggestion.")
        model.suggestMessage(id)
        XCTAssertNil(model.suggestion(id))

        model.commitMessages?.kind = .off
        XCTAssertFalse(model.showsSuggestMessage)
        model.setAllIncluded(true, in: id)
        model.suggestMessageFromShortcut()
        XCTAssertNil(model.suggestion(id))
        XCTAssertTrue(provider.prompts.isEmpty)
    }

    func testShortcutSuggestsThenCancels() async throws {
        let dir = try await repoWithChanges()
        let provider = StubProvider(.success(CommitMessageSuggestion(subject: "x", body: "")), delay: .seconds(30))
        let (model, id) = try await makeModel(dir, provider: provider)
        model.suggestMessageFromShortcut()
        XCTAssertEqual(model.suggestion(id), .running)
        model.suggestMessageFromShortcut()
        XCTAssertNil(model.suggestion(id))
    }

    func testCommittingClearsTheSuggestion() async throws {
        let dir = try await repoWithChanges()
        let (model, id) = try await makeModel(
            dir,
            provider: StubProvider(.success(CommitMessageSuggestion(subject: "Add docs", body: "")))
        )
        model.suggestMessage(id)
        try await settle(model, id)
        model.commit(id, andPush: false)
        for _ in 0 ..< 400 where model.pending[id] != nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        let subject = try await fixture.git(["log", "-1", "--format=%s"], in: dir)
        XCTAssertEqual(subject, "Add docs")
        XCTAssertNil(model.suggestion(id))
    }
}
