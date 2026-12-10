import Foundation
@testable import HootCore
@testable import HootDesign
@testable import HootFeatures
@testable import HootGit
import HootTestSupport
import XCTest

@MainActor
final class GraphModelTests: XCTestCase {
    private var fixture: GitFixture!
    private var defaults: UserDefaults!
    private let suiteName = "io.github.yulianggoh.hoot.tests.graphmodel"

    override func setUp() async throws {
        fixture = try GitFixture()
        UserDefaults().removePersistentDomain(forName: suiteName)
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() async throws {
        UserDefaults().removePersistentDomain(forName: suiteName)
        defaults = nil
        fixture = nil
    }

    private func makeStore(with repoURL: URL) async throws -> (RepositoryStore, UUID) {
        let persistence = RepositoryPersistence(fileURL: fixture.url("repos.json"))
        let store = RepositoryStore(runner: fixture.runner, persistence: persistence, watchesFiles: false)
        _ = try await store.add(repoURL)
        await store.refreshAll()
        let id = try XCTUnwrap(store.items.first?.id)
        return (store, id)
    }

    private func commitFile(_ path: String, content: String, message: String, in dir: URL) async throws -> String {
        try fixture.write(content, to: path, in: dir)
        try await fixture.commitAll(message, in: dir)
        return try await fixture.git(["rev-parse", "HEAD"], in: dir).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func testLoadSelectsHeadAndFiltersRefsPersistently() async throws {
        let dir = try await fixture.makeRepo("graph-filter")
        try await fixture.git(["switch", "-q", "-c", "feat/side"], in: dir)
        let sideHash = try await commitFile("side.txt", content: "side\n", message: "Side commit", in: dir)
        try await fixture.git(["switch", "-q", "main"], in: dir)
        let mainHash = try await commitFile("main.txt", content: "main\n", message: "Main commit", in: dir)

        let (store, id) = try await makeStore(with: dir)
        let model = GraphModel(repositoryID: id, repositoryName: "graph-filter", store: store, defaults: defaults)
        defer { model.close() }

        await model.load()
        XCTAssertEqual(model.selectedHash, mainHash)
        XCTAssertEqual(model.commits.count, 3)
        XCTAssertEqual(model.layoutRows.count, 3)
        XCTAssertTrue(model.commits.contains { $0.hash == sideHash })

        // Hide feat/side -> only main's 2 commits remain
        model.toggleRef("refs/heads/feat/side")
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertFalse(model.isShowingAllRefs)
        XCTAssertFalse(model.commits.contains { $0.hash == sideHash })
        XCTAssertEqual(model.commits.count, 2)

        // New model with same defaults restores the sidebar choice
        let restored = GraphModel(repositoryID: id, repositoryName: "graph-filter", store: store, defaults: defaults)
        defer { restored.close() }
        XCTAssertTrue(restored.hiddenRefs.contains("refs/heads/feat/side"))

        // Show all restores feat/side
        model.showAllRefs()
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertTrue(model.isShowingAllRefs)
        XCTAssertEqual(model.commits.count, 3)
    }

    func testSearchStepsThroughMatchesAndLoadsMorePages() async throws {
        let dir = try await fixture.makeRepo("graph-search")
        let oldMatch = try await commitFile("a.txt", content: "a\n", message: "needle oldest", in: dir)
        for index in 1 ... 5 {
            _ = try await commitFile("f\(index).txt", content: "\(index)\n", message: "filler \(index)", in: dir)
        }
        let newMatch = try await commitFile("b.txt", content: "b\n", message: "needle newest", in: dir)

        let (store, id) = try await makeStore(with: dir)
        // Small pageSize=2 forces pagination when stepping to the older match.
        let model = GraphModel(
            repositoryID: id,
            repositoryName: "graph-search",
            store: store,
            pageSize: 2,
            defaults: defaults
        )
        defer { model.close() }

        await model.load()
        XCTAssertEqual(model.commits.count, 2)
        XCTAssertTrue(model.hasMore)

        model.searchQuery = "needle"
        await model.performSearch()
        XCTAssertEqual(model.searchMatches.count, 2)
        XCTAssertEqual(model.currentMatchIndex, 0)
        XCTAssertEqual(model.selectedHash, newMatch)

        // Next match is beyond the first page; stepping to it must load more pages automatically.
        await model.nextMatch()
        XCTAssertEqual(model.currentMatchIndex, 1)
        XCTAssertEqual(model.selectedHash, oldMatch)
        XCTAssertTrue(model.commits.contains { $0.hash == oldMatch })

        // Previous match wraps back to index 0
        await model.previousMatch()
        XCTAssertEqual(model.currentMatchIndex, 0)
        XCTAssertEqual(model.selectedHash, newMatch)

        model.clearSearch()
        XCTAssertTrue(model.searchMatches.isEmpty)
        XCTAssertNil(model.currentMatchIndex)
    }

    func testSelectionSurvivesRefreshAndAccessibilityLabelMatchesSpec() async throws {
        let (_, clone) = try await fixture.makeRemoteAndClone("graph-refresh")
        let targetHash = try await commitFile("work.txt", content: "v1\n", message: "Keep selected", in: clone)
        _ = try await commitFile("work2.txt", content: "v2\n", message: "Top commit", in: clone)

        let (store, id) = try await makeStore(with: clone)
        var copiedText: String?
        let model = GraphModel(
            repositoryID: id,
            repositoryName: "graph-refresh",
            store: store,
            defaults: defaults,
            copyToPasteboard: { copiedText = $0 }
        )
        defer { model.close() }

        await model.load()
        model.selectCommit(targetHash)
        XCTAssertEqual(model.selectedHash, targetHash)

        // New commit arrives; refresh preserves selection
        _ = try await commitFile("work3.txt", content: "v3\n", message: "Arrived later", in: clone)
        await model.refresh()
        XCTAssertEqual(model.selectedHash, targetHash)
        XCTAssertEqual(model.commits.first?.subject, "Arrived later")

        // Copy hash action
        model.copySelectedHash()
        XCTAssertEqual(copiedText, targetHash)

        // Keyboard up/down navigation
        model.selectPreviousCommit()
        XCTAssertEqual(model.selectedHash, model.commits[1].hash)
        model.selectNextCommit()
        XCTAssertEqual(model.selectedHash, targetHash)

        // VoiceOver accessibility label includes subject, author, date, branches
        let top = try XCTUnwrap(model.commits.first)
        let label = model.accessibilityLabel(for: top)
        XCTAssertTrue(label.contains("Arrived later"))
        XCTAssertTrue(label.contains("branches main"))
    }
}
