import AppKit
import Foundation
import HootCore
import HootDesign
import HootGit
import Observation

/// State and actions for one repository's full graph window (Phase 19).
@MainActor
@Observable
public final class GraphModel {
    public enum DetailState: Equatable {
        case idle
        case loading
        case loaded(CommitDetail)
        case failed(String)

        public var detail: CommitDetail? {
            if case let .loaded(detail) = self {
                return detail
            }
            return nil
        }
    }

    public struct OpenFile: Equatable {
        public var file: CommitFile
        public var state: OpenDiff.State
        public var rows: [DiffRow] = []
    }

    public let repositoryID: UUID
    public let repositoryName: String
    public let pageSize: Int

    // Refs & sidebar filter
    public internal(set) var graphRefs = GraphRefs(refs: [], headCommit: nil, headBranch: nil)
    public internal(set) var refsByCommit: [String: [GraphRef]] = [:]
    public var hiddenRefs: Set<String> = []
    public var isSidebarVisible = true

    // Graph rows & incremental lane layout
    public internal(set) var commits: [Commit] = []
    public internal(set) var layoutRows: [LaneLayout.Row] = []
    public internal(set) var columns = 1
    public internal(set) var isLoading = false
    public internal(set) var isLoadingMore = false
    public internal(set) var hasMore = false
    public internal(set) var error: GitError?

    // Selection & commit detail
    public internal(set) var selectedHash: String?
    public internal(set) var scrollTarget: String?
    public internal(set) var detailState: DetailState = .idle
    public internal(set) var openFile: OpenFile?
    public internal(set) var lastFile: String?
    public internal(set) var webRemote: RemoteWebURL?
    public internal(set) var revertError: GitError?
    public internal(set) var isReverting = false
    public internal(set) var statusMessage: String?
    /// Merge Into Current Branch…, shown as a sheet (Phase 22).
    public internal(set) var mergeSheet: MergeSheetModel?

    // Search
    public var searchQuery = ""
    public internal(set) var searchMatches: [Commit] = []
    public internal(set) var searchMatchHashes: Set<String> = []
    public internal(set) var currentMatchIndex: Int?
    public internal(set) var isSearching = false
    public var searchFocusRequests = 0

    // Dependencies
    @ObservationIgnored let store: RepositoryStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored let confirmRevert: @MainActor (String) async -> Bool
    @ObservationIgnored let openURL: @MainActor (URL) -> Void
    @ObservationIgnored let copyToPasteboard: @MainActor (String) -> Void
    @ObservationIgnored private var stream: GraphLogStream?
    @ObservationIgnored private var builder = LaneLayout.Builder()
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var loadGeneration = 0
    @ObservationIgnored var detailTask: Task<Void, Never>?
    @ObservationIgnored var fileDiffTask: Task<Void, Never>?
    @ObservationIgnored var searchTask: Task<Void, Never>?
    @ObservationIgnored private var statusTask: Task<Void, Never>?
    @ObservationIgnored private var lastObservedSnapshot: RepoSnapshot?

    private var hiddenRefsDefaultsKey: String {
        "HootGraphHiddenRefs-\(repositoryID.uuidString)"
    }

    public init(
        repositoryID: UUID,
        repositoryName: String,
        store: RepositoryStore,
        pageSize: Int = 500,
        defaults: UserDefaults = .standard,
        confirmRevert: @escaping @MainActor (String) async -> Bool = { _ in false },
        openURL: @escaping @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) },
        copyToPasteboard: @escaping @MainActor (String) -> Void = { text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
    ) {
        self.repositoryID = repositoryID
        self.repositoryName = repositoryName
        self.store = store
        self.pageSize = pageSize
        self.defaults = defaults
        self.confirmRevert = confirmRevert
        self.openURL = openURL
        self.copyToPasteboard = copyToPasteboard

        if let saved = defaults.stringArray(forKey: "HootGraphHiddenRefs-\(repositoryID.uuidString)") {
            hiddenRefs = Set(saved)
        }
    }

    // MARK: - Lifecycle & Loading

    /// Loads refs and the first page of commits. Selects `commitHash` if provided, else `HEAD`, else the first commit.
    public func load(selecting commitHash: String? = nil) async {
        loadGeneration += 1
        let generation = loadGeneration
        cancelActiveStream()
        isLoading = true
        error = nil
        commits = []
        layoutRows = []
        columns = 1
        hasMore = false

        do throws(GitError) {
            let loadedRefs = try await store.graphRefs(repositoryID)
            guard generation == loadGeneration else { return }
            graphRefs = loadedRefs
            refsByCommit = loadedRefs.byCommit

            let validNames = Set(loadedRefs.refs.map(\.fullName))
            let pruned = hiddenRefs.intersection(validNames)
            if pruned != hiddenRefs {
                hiddenRefs = pruned
                saveHiddenRefs()
            }

            webRemote = await store.webRemote(repositoryID)
            guard generation == loadGeneration else { return }

            let logStream = try await store.graphLog(repositoryID, refs: activeRefsFilter)
            guard generation == loadGeneration else {
                logStream.cancel()
                return
            }
            stream = logStream
            builder = LaneLayout.Builder(mainTip: loadedRefs.headCommit)

            let firstPage = try await nextPage(from: logStream)
            guard generation == loadGeneration else { return }
            appendCommits(firstPage)
            isLoading = false

            let target = commitHash ?? loadedRefs.headCommit ?? commits.first?.hash
            if let target {
                await selectAndEnsureLoaded(target)
            }
        } catch {
            guard generation == loadGeneration, error.kind != .cancelled else { return }
            isLoading = false
            self.error = error
        }
    }

    /// Reloads refs and commits while preserving the current selection (for FileWatcher live updates and ⌘R).
    public func refresh() async {
        let previousSelection = selectedHash
        await load(selecting: previousSelection)
        if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            await performSearch()
        }
    }

    /// Called when the repository's snapshot updates from `FileWatcher` or a Git action.
    public func snapshotDidChange(_ snapshot: RepoSnapshot) {
        let previous = lastObservedSnapshot
        lastObservedSnapshot = snapshot
        guard let previous else { return }
        let headChanged = previous.status?.branch != snapshot.status?.branch
        let activityChanged = previous.status?.lastActivity != snapshot.status?.lastActivity
        guard headChanged || activityChanged else { return }
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            await self?.refresh()
        }
    }

    public func loadMoreIfNeeded(currentIndex: Int) {
        guard hasMore, !isLoading, !isLoadingMore, currentIndex >= commits.count - 40 else { return }
        Task {
            await loadNextPage()
        }
    }

    @discardableResult
    public func loadNextPage() async -> Int {
        guard hasMore, !isLoadingMore, let stream else { return 0 }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do throws(GitError) {
            let page = try await nextPage(from: stream)
            appendCommits(page)
            return page.count
        } catch {
            if error.kind != .cancelled {
                self.error = error
            }
            return 0
        }
    }

    public func close() {
        cancelStreamAndTasks()
    }

    func clearSearchResults() {
        searchMatches = []
        searchMatchHashes = []
        currentMatchIndex = nil
        isSearching = false
    }

    func showStatus(_ message: String) {
        statusTask?.cancel()
        statusMessage = message
        statusTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            self?.statusMessage = nil
        }
    }

    func saveHiddenRefs() {
        if hiddenRefs.isEmpty {
            defaults.removeObject(forKey: hiddenRefsDefaultsKey)
        } else {
            defaults.set(Array(hiddenRefs).sorted(), forKey: hiddenRefsDefaultsKey)
        }
    }

    /// Waits for a reload started by a filter change or a snapshot update to finish (for tests).
    func waitForPendingLoad() async {
        await loadTask?.value
    }

    func reloadForFilterChange() {
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            guard let self else { return }
            await refresh()
        }
    }

    private func nextPage(from stream: GraphLogStream) async throws(GitError) -> [Commit] {
        do {
            let page = try await stream.nextPage(limit: pageSize)
            hasMore = page.count == pageSize
            return page
        } catch let error as GitError {
            throw error
        } catch is CancellationError {
            throw GitError(kind: .cancelled)
        } catch {
            throw GitError(kind: .unknown, output: error.localizedDescription)
        }
    }

    private func appendCommits(_ newCommits: [Commit]) {
        guard !newCommits.isEmpty else { return }
        commits.append(contentsOf: newCommits)
        builder.append(contentsOf: newCommits.map { LaneLayout.Commit(id: $0.hash, parents: $0.parents) })
        layoutRows = builder.rows
        columns = max(builder.columns, 1)
    }

    private func cancelActiveStream() {
        detailTask?.cancel()
        fileDiffTask?.cancel()
        searchTask?.cancel()
        stream?.cancel()
        stream = nil
    }

    private func cancelStreamAndTasks() {
        loadGeneration += 1
        loadTask?.cancel()
        cancelActiveStream()
    }
}
