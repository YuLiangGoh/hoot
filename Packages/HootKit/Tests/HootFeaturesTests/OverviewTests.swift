import Foundation
import HootCore
import HootDesign
@testable import HootFeatures
import HootGit
import XCTest

private func item(
    _ name: String,
    branch: String? = "main",
    changes: Int = 0,
    ahead: Int = 0,
    behind: Int = 0,
    upstream: String? = "origin/main",
    refreshError: GitError.Kind? = nil,
    fetchError: GitError.Kind? = nil,
    checking: Bool = false
) -> RepoItem {
    let files = (0 ..< changes).map { FileChange(path: "f\($0).txt", kind: .modified, statusCode: ".M") }
    let status = RepoStatus(
        branch: BranchStatus(head: branch, commit: "1a2b3c4d5e", upstream: upstream, ahead: ahead, behind: behind),
        changes: files
    )
    var snapshot = RepoSnapshot(status: checking ? nil : status)
    snapshot.refreshError = refreshError.map { GitError(kind: $0) }
    snapshot.fetchError = fetchError.map { GitError(kind: $0, command: ["fetch"], exitCode: 128, output: "fatal: nope") }
    return RepoItem(repository: Repository(path: URL(fileURLWithPath: "/code/\(name)"), displayName: name), snapshot: snapshot)
}

final class ErrorCopyTests: XCTestCase {
    func testEveryErrorExplainsWhatFailedAndWhatToDo() {
        let kinds: [GitError.Kind] = [
            .gitNotFound, .pathMissing, .notARepository, .authenticationFailed, .sshKeyRejected,
            .hostKeyVerificationFailed, .certificateUntrusted, .networkUnavailable, .remoteRepositoryNotFound,
            .pushRejected,
            .mergeConflict(paths: ["a.txt"]), .localChangesWouldBeOverwritten(paths: ["a", "b"]), .divergentBranches,
            .operationInProgress(.rebase), .noUpstream, .noRemote, .nothingToCommit, .emptyMessage, .indexLocked,
            .permissionDenied, .hookFailed, .cannotRevertMerge, .invalidBranchName, .branchAlreadyExists,
            .branchNotFound, .timedOut, .cancelled, .unknown,
        ]
        for kind in kinds {
            let copy = ErrorCopy(GitError(kind: kind), action: .pull, remote: "origin")
            XCTAssertEqual(copy.title, "Couldn’t pull from origin")
            XCTAssertTrue(copy.message.hasSuffix("."), "\(kind): a full sentence")
            // Hoot never speaks in the first person (design README).
            for word in [" I ", "I’m", " we ", "We "] {
                XCTAssertFalse(copy.message.contains(word), "\(kind): \(copy.message)")
            }
        }
    }

    func testTitlesNameTheAction() {
        let error = GitError(kind: .networkUnavailable)
        XCTAssertEqual(ErrorCopy(error, action: .fetch, remote: "origin").title, "Couldn’t fetch from origin")
        XCTAssertEqual(ErrorCopy(error, action: .push, remote: "upstream").title, "Couldn’t push to upstream")
        XCTAssertEqual(ErrorCopy(error, action: .switchBranch).title, "Couldn’t switch branches")
        XCTAssertEqual(ErrorCopy(error, action: .createBranch).title, "Couldn’t create branch")
        XCTAssertEqual(ErrorCopy(error, action: nil).title, "Couldn’t read this repository")
        XCTAssertEqual(ErrorCopy(GitError(kind: .notARepository), action: nil).title, "Not a Git repository")
    }

    func testSpecificDetailsAreNamed() {
        XCTAssertEqual(
            ErrorCopy(GitError(kind: .sshKeyRejected), action: .fetch).message,
            "The server rejected your SSH key. Check that the key is loaded with `ssh-add -l`, then try again."
        )
        XCTAssertTrue(
            ErrorCopy(GitError(kind: .mergeConflict(paths: ["src/a.ts"])), action: .pull).message
                .contains("`src/a.ts`")
        )
        XCTAssertTrue(
            ErrorCopy(GitError(kind: .operationInProgress(.cherryPick)), action: .pull).message
                .hasPrefix("A cherry-pick")
        )
    }
}

final class OverviewPresentationTests: XCTestCase {
    func testRowShowsTheMostImportantProblem() {
        XCTAssertEqual(OverviewPresentation.problem(item("a", refreshError: .pathMissing), failure: nil), .unavailable)
        let fetchFailed = item("b", fetchError: .sshKeyRejected)
        XCTAssertEqual(
            OverviewPresentation.rowModel(fetchFailed, failure: nil).problem,
            .error(title: "Couldn’t fetch from origin")
        )
        XCTAssertNil(OverviewPresentation.problem(item("c"), failure: nil))
    }

    func testUnreachableRemoteIsANoteNotAProblem() {
        let offline = item("work-api", changes: 2, upstream: "upstream/main", fetchError: .networkUnavailable)
        XCTAssertNil(OverviewPresentation.problem(offline, failure: nil))
        let row = OverviewPresentation.rowModel(offline, failure: nil)
        XCTAssertNil(row.problem)
        XCTAssertEqual(row.unreachableRemote, "upstream")
        XCTAssertEqual(row.accessibilityLabel, "work-api, branch main, 2 changed files, upstream not reachable")
        XCTAssertNil(OverviewPresentation.rowModel(item("b"), failure: nil).unreachableRemote)
    }

    func testFailedPushOrPullClearsOnceThereIsNothingLeftToDo() {
        let push = ActionFailure(action: .push, error: GitError(kind: .pushRejected))
        XCTAssertEqual(
            OverviewPresentation.problem(item("a", ahead: 2), failure: push),
            .failed(action: .push, error: GitError(kind: .pushRejected))
        )
        XCTAssertNil(OverviewPresentation.problem(item("a", ahead: 0), failure: push), "pushed from Terminal meanwhile")
        let pull = ActionFailure(action: .pull, error: GitError(kind: .divergentBranches))
        XCTAssertNil(OverviewPresentation.problem(item("a", behind: 0), failure: pull))
    }

    func testRowShowsPin() {
        var pinned = item("a")
        XCTAssertFalse(OverviewPresentation.rowModel(pinned, failure: nil).isPinned)
        pinned.repository.isPinned = true
        XCTAssertTrue(OverviewPresentation.rowModel(pinned, failure: nil).isPinned)
    }

    func testBranchLabels() {
        XCTAssertEqual(OverviewPresentation.rowModel(item("a", branch: "feat/x"), failure: nil).branch, "feat/x")
        XCTAssertEqual(OverviewPresentation.rowModel(item("a", branch: nil), failure: nil).branch, "detached at 1a2b3c4")
        var merging = item("a")
        merging.snapshot.status?.operationInProgress = .merge
        XCTAssertEqual(OverviewPresentation.branchLabel(merging.snapshot.status), "main · merging")
        XCTAssertEqual(OverviewPresentation.rowModel(item("a", checking: true), failure: nil).branch, "")
    }

    func testBusyLabels() {
        XCTAssertEqual(OverviewPresentation.busyLabel(item("a", checking: true).snapshot), "Checking…")
        var pulling = item("a").snapshot
        pulling.busyAction = .pull
        XCTAssertEqual(OverviewPresentation.busyLabel(pulling), "Pulling…")
        XCTAssertNil(OverviewPresentation.busyLabel(item("a").snapshot))
    }

    /// The menu bar owl acts out the most visible running action, and ignores fetches.
    func testMenuBarActivity() {
        XCTAssertNil(OverviewPresentation.menuBarActivity([]))
        XCTAssertNil(OverviewPresentation.menuBarActivity([.fetch, .fetch]))
        XCTAssertEqual(OverviewPresentation.menuBarActivity([.fetch, .commit]), .commit)
        XCTAssertEqual(OverviewPresentation.menuBarActivity([.discard, .pull, .commit]), .pull)
        XCTAssertEqual(OverviewPresentation.menuBarActivity([.pull, .push]), .push)
        XCTAssertEqual(OverviewPresentation.menuBarActivity([.fetch, .createBranch]), .switchBranch)
        XCTAssertEqual(OverviewPresentation.menuBarActivity([.popStash]), .stash)
    }

    func testOwl() {
        let changes = MenuBarSummary(state: .changes, changedFileCount: 11)
        XCTAssertEqual(OverviewPresentation.owlState(changes, isLoading: false, hasRepositories: true), .awake)
        XCTAssertEqual(OverviewPresentation.owlState(changes, isLoading: true, hasRepositories: true), .awake)
        XCTAssertEqual(
            OverviewPresentation
                .owlState(MenuBarSummary(state: .error, changedFileCount: 0), isLoading: false, hasRepositories: true),
            .error
        )
        XCTAssertEqual(
            OverviewPresentation
                .owlState(MenuBarSummary(state: .pull, changedFileCount: 0), isLoading: false, hasRepositories: true),
            .pull
        )
        XCTAssertEqual(
            OverviewPresentation
                .owlState(MenuBarSummary(state: .clean, changedFileCount: 0), isLoading: false, hasRepositories: false),
            .asleep
        )
        XCTAssertEqual(OverviewPresentation.menuBarLabel(changes, state: .awake), "Hoot, 11 changed files")
        XCTAssertEqual(
            OverviewPresentation.menuBarLabel(MenuBarSummary(state: .error, changedFileCount: 1), state: .error),
            "Hoot, a repository needs attention, 1 changed file"
        )
    }

    func testFooterText() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertNil(OverviewPresentation.updatedText(nil, now: now))
        XCTAssertEqual(OverviewPresentation.updatedText(now.addingTimeInterval(-20), now: now), "just now")
        XCTAssertEqual(OverviewPresentation.updatedText(now.addingTimeInterval(-125), now: now), "2 min ago")
        XCTAssertEqual(OverviewPresentation.updatedText(now.addingTimeInterval(-7300), now: now), "2 h ago")
        XCTAssertEqual(OverviewPresentation.autoFetchText(.fifteenMinutes), "Auto-fetch every 15 min")
        XCTAssertEqual(OverviewPresentation.autoFetchText(.off), "Auto-fetch off")
    }

    func testSuccessMessagesStateTheResult() {
        let behind = item("web", branch: "feat/login", behind: 3).snapshot
        XCTAssertEqual(
            OverviewPresentation.successMessage(.pull, name: "web", before: behind, after: nil),
            "Pulled 3 commits into feat/login."
        )
        let ahead = item("api", ahead: 1).snapshot
        XCTAssertEqual(
            OverviewPresentation.successMessage(.push, name: "api", before: ahead, after: nil),
            "Pushed 1 commit to origin/main."
        )
        XCTAssertEqual(
            OverviewPresentation.successMessage(.fetch, name: "api", before: ahead, after: ahead),
            "api is up to date."
        )
        XCTAssertEqual(
            OverviewPresentation.successMessage(.fetch, name: "web", before: behind, after: behind),
            "web: 3 incoming commits."
        )
    }

    func testScanSummary() {
        let repo = Repository(path: URL(fileURLWithPath: "/code/a"))
        XCTAssertEqual(
            PopoverModel.scanSummary(.init(added: [repo, repo], alreadyAdded: 0, failed: []), folder: "code"),
            "Added 2 repositories from code."
        )
        XCTAssertEqual(
            PopoverModel.scanSummary(.init(added: [], alreadyAdded: 3, failed: []), folder: "code"),
            "Every repository in code is already in Hoot."
        )
        XCTAssertEqual(
            PopoverModel.scanSummary(.init(added: [], alreadyAdded: 0, failed: []), folder: "code"),
            "No Git repositories found in code."
        )
    }
}

/// Keyboard order with a store whose saved repositories haven't been read yet (no Git needed).
@MainActor
final class PopoverModelKeyboardTests: XCTestCase {
    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeModel(_ names: [String]) throws -> PopoverModel {
        let persistence = RepositoryPersistence(fileURL: directory.appendingPathComponent("repositories.json"))
        try persistence.save(names.map { Repository(path: directory.appendingPathComponent($0)) })
        let runner = try XCTUnwrap(GitRunner(preferredPath: nil))
        let store = RepositoryStore(runner: runner, persistence: persistence, watchesFiles: false)
        store.loadSaved()
        return PopoverModel(store: store)
    }

    /// The plan's keyboard rule: when the list re-sorts, focus stays at its place, not on the row that moved.
    func testFocusStaysInPlaceWhenTheFocusedRowMoves() {
        let ids = (0 ..< 6).map { _ in PopoverFocus.row(UUID()) }
        let (one, two, three, four, five, six) = (ids[0], ids[1], ids[2], ids[3], ids[4], ids[5])
        // three is pushed and drops to the bottom: focus stays third, now on four.
        XCTAssertEqual(
            PopoverModel.focusAfterReorder(three, from: [one, two, three, four, five, six], to: [
                one,
                two,
                four,
                five,
                six,
                three,
            ]),
            four
        )
        // two moves away instead: three shifts up one place but didn't move, so it keeps focus.
        XCTAssertEqual(
            PopoverModel.focusAfterReorder(three, from: [one, two, three, four, five, six], to: [
                one,
                three,
                four,
                five,
                six,
                two,
            ]),
            three
        )
        // A group opened above: everything shifts down, nothing moved.
        let header = PopoverFocus.group(UUID())
        XCTAssertEqual(
            PopoverModel.focusAfterReorder(three, from: [one, two, three], to: [header, four, five, one, two, three]),
            three
        )
        // The last row moves up to the top: focus stays last.
        XCTAssertEqual(
            PopoverModel.focusAfterReorder(six, from: [one, two, three, four, five, six], to: [six, one, two, three, four, five]),
            five
        )
        // Unchanged, or the focused row gone (filtered out): left alone.
        XCTAssertEqual(PopoverModel.focusAfterReorder(three, from: [one, two, three], to: [one, two, three]), three)
        XCTAssertEqual(PopoverModel.focusAfterReorder(three, from: [one, two, three], to: [one, two]), three)
    }

    func testArrowsMoveBetweenSearchAndRows() throws {
        let model = try makeModel(["a", "b"])
        let ids = model.visibleItems.map(\.id)
        model.focus = .search
        model.moveFocus(by: 1)
        XCTAssertEqual(model.focus, .row(ids[0]))
        model.moveFocus(by: 1)
        XCTAssertEqual(model.focus, .row(ids[1]))
        model.moveFocus(by: 1)
        XCTAssertEqual(model.focus, .row(ids[1]), "stays on the last row")
        model.moveFocus(by: -1)
        model.moveFocus(by: -1)
        XCTAssertEqual(model.focus, .search, "↑ from the first row returns to search")
    }

    func testEscapeOrder() throws {
        let model = try makeModel(["a", "b"])
        let first = try XCTUnwrap(model.visibleItems.first).id
        model.focus = .search
        model.searchText = "a"
        XCTAssertTrue(model.handleEscape())
        XCTAssertEqual(model.searchText, "", "1. clears the search")
        XCTAssertTrue(model.handleEscape())
        XCTAssertEqual(model.focus, .row(first), "2. leaves the field")
        model.expandedID = first
        XCTAssertTrue(model.handleEscape())
        XCTAssertNil(model.expandedID, "3. collapses the expanded repository")
        XCTAssertFalse(model.handleEscape(), "4. closes the popover")
    }

    func testSearchOrFilterChangeCollapses() throws {
        let model = try makeModel(["a"])
        model.expandedID = model.visibleItems.first?.id
        model.filter = .changed
        XCTAssertNil(model.expandedID)
    }

    /// The list slides in from the side of the filter chosen, and not before a filter is chosen.
    func testFilterChangeRecordsDirection() throws {
        let model = try makeModel(["a"])
        XCTAssertFalse(model.hasSwitchedFilter)
        model.filter = .all
        XCTAssertFalse(model.hasSwitchedFilter, "the same filter again isn't a switch")
        model.filter = .needsPull
        XCTAssertTrue(model.hasSwitchedFilter)
        XCTAssertTrue(model.filterMovedForward)
        model.filter = .changed
        XCTAssertFalse(model.filterMovedForward)
    }

    func testCheckingRowsDoNotExpand() throws {
        let model = try makeModel(["a"])
        let id = try XCTUnwrap(model.visibleItems.first).id
        model.toggleExpanded(id)
        XCTAssertNil(model.expandedID, "still Checking…")
    }

    func testWithoutGitTheOwlShowsAnError() {
        XCTAssertEqual(PopoverModel(store: nil).owlState, .error)
    }
}
