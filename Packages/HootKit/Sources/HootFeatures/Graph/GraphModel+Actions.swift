import Foundation
import HootCore
import HootDesign
import HootGit

// MARK: - Selection, Search, File Diffs & Commit Actions

public extension GraphModel {
    // MARK: - Derived sidebar data & ref filtering

    var localBranches: [GraphRef] {
        graphRefs.refs.filter {
            if case .localBranch = $0.kind {
                return true
            }
            return false
        }
    }

    var remoteGroups: [(remote: String, refs: [GraphRef])] {
        var byRemote: [String: [GraphRef]] = [:]
        for ref in graphRefs.refs {
            if case let .remoteBranch(remote, _) = ref.kind {
                byRemote[remote, default: []].append(ref)
            }
        }
        return byRemote.keys.sorted().map { ($0, byRemote[$0] ?? []) }
    }

    var tags: [GraphRef] {
        graphRefs.refs.filter {
            if case .tag = $0.kind {
                return true
            }
            return false
        }
    }

    var isShowingAllRefs: Bool {
        hiddenRefs.isEmpty
    }

    /// The refs argument for `graphLog` / `searchCommits`: `nil` means `--all`.
    var activeRefsFilter: [String]? {
        guard !hiddenRefs.isEmpty else { return nil }
        return graphRefs.refs.map(\.fullName).filter { !hiddenRefs.contains($0) }
    }

    var isCurrentRepoDirty: Bool {
        store.items.first { $0.id == repositoryID }?.snapshot.status?.hasChanges == true
    }

    var revertAvailability: RevertAvailability {
        guard let detail = detailState.detail else { return .hidden }
        if detail.parents.count > 1 {
            return .hidden
        }
        if let operation = store.items.first(where: { $0.id == repositoryID })?.snapshot.status?.operationInProgress {
            return .unavailable(reason: "Finish the \(operation.rawValue) in progress before reverting.")
        }
        if isCurrentRepoDirty {
            return .unavailable(reason: "Commit or stash your changes before reverting.")
        }
        return .available
    }

    func isRefVisible(_ fullName: String) -> Bool {
        !hiddenRefs.contains(fullName)
    }

    func toggleRef(_ fullName: String) {
        if hiddenRefs.contains(fullName) {
            hiddenRefs.remove(fullName)
        } else {
            hiddenRefs.insert(fullName)
        }
        saveHiddenRefs()
        reloadForFilterChange()
    }

    func showAllRefs() {
        guard !hiddenRefs.isEmpty else { return }
        hiddenRefs.removeAll()
        saveHiddenRefs()
        reloadForFilterChange()
    }

    func showOnlyRef(_ fullName: String) {
        let all = Set(graphRefs.refs.map(\.fullName))
        hiddenRefs = all.subtracting([fullName])
        saveHiddenRefs()
        reloadForFilterChange()
    }

    // MARK: - Selection & Navigation

    func selectCommit(_ hash: String?, scroll: Bool = false) {
        guard selectedHash != hash else {
            if scroll, let hash {
                scrollTarget = hash
            }
            return
        }
        selectedHash = hash
        if scroll, let hash {
            scrollTarget = hash
        }
        openFile = nil
        lastFile = nil
        revertError = nil
        fileDiffTask?.cancel()
        detailTask?.cancel()

        guard let hash else {
            detailState = .idle
            return
        }
        detailState = .loading
        detailTask = Task { [weak self] in
            guard let self else { return }
            do throws(GitError) {
                let detail = try await store.commitDetail(repositoryID, hash: hash)
                guard !Task.isCancelled, selectedHash == hash else { return }
                detailState = .loaded(detail)
            } catch {
                guard !Task.isCancelled, error.kind != .cancelled, selectedHash == hash else { return }
                detailState = .failed(ErrorCopy.message(error, action: nil))
            }
        }
    }

    /// Selects `hash` and scrolls to it, loading additional pages if `hash` is further down in history.
    func selectAndEnsureLoaded(_ hash: String) async {
        while !commits.contains(where: { $0.hash == hash }), hasMore {
            let loaded = await loadNextPage()
            if loaded == 0 {
                break
            }
        }
        if commits.contains(where: { $0.hash == hash }) {
            selectCommit(hash, scroll: true)
        } else if let fallback = graphRefs.headCommit, commits.contains(where: { $0.hash == fallback }) {
            selectCommit(fallback, scroll: true)
        } else if let first = commits.first {
            selectCommit(first.hash, scroll: true)
        } else {
            selectCommit(nil)
        }
    }

    func selectNextCommit() {
        guard !commits.isEmpty else { return }
        guard let selectedHash, let idx = commits.firstIndex(where: { $0.hash == selectedHash }) else {
            selectCommit(commits[0].hash, scroll: true)
            return
        }
        let next = idx + 1
        if next < commits.count {
            selectCommit(commits[next].hash, scroll: true)
            loadMoreIfNeeded(currentIndex: next)
        }
    }

    func selectPreviousCommit() {
        guard !commits.isEmpty else { return }
        guard let selectedHash, let idx = commits.firstIndex(where: { $0.hash == selectedHash }) else {
            selectCommit(commits[0].hash, scroll: true)
            return
        }
        let prev = idx - 1
        if prev >= 0 {
            selectCommit(commits[prev].hash, scroll: true)
        }
    }

    // MARK: - Commit file diff

    func showCommitFile(_ path: String) {
        guard let detail = detailState.detail,
              let file = detail.files.first(where: { $0.path == path })
        else { return }
        fileDiffTask?.cancel()
        lastFile = path
        openFile = OpenFile(file: file, state: .loading)
        fileDiffTask = Task { [weak self] in
            guard let self else { return }
            do throws(GitError) {
                let diff = try await store.diff(repositoryID, of: file, in: detail)
                guard !Task.isCancelled, openFile?.file.path == path else { return }
                var rows: [DiffRow] = []
                if case let .text(hunks) = diff.content {
                    rows = DiffPresentation.rows(hunks)
                }
                openFile = OpenFile(file: file, state: .loaded(diff), rows: rows)
            } catch {
                guard !Task.isCancelled, error.kind != .cancelled, openFile?.file.path == path else { return }
                openFile = OpenFile(file: file, state: .failed(ErrorCopy.message(error, action: nil)))
            }
        }
    }

    func closeCommitFile() {
        fileDiffTask?.cancel()
        openFile = nil
    }

    // MARK: - Search

    func focusSearch() {
        searchFocusRequests += 1
    }

    func performSearch() async {
        searchTask?.cancel()
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            clearSearchResults()
            return
        }
        isSearching = true
        do throws(GitError) {
            let matches = try await store.searchCommits(repositoryID, query: query, refs: activeRefsFilter, limit: 200)
            guard !Task.isCancelled else { return }
            searchMatches = matches
            searchMatchHashes = Set(matches.map(\.hash))
            isSearching = false
            if let first = matches.first {
                currentMatchIndex = 0
                await selectAndEnsureLoaded(first.hash)
            } else {
                currentMatchIndex = nil
            }
        } catch {
            isSearching = false
            if error.kind != .cancelled {
                clearSearchResults()
            }
        }
    }

    func nextMatch() async {
        guard !searchMatches.isEmpty else { return }
        let next = currentMatchIndex.map { ($0 + 1) % searchMatches.count } ?? 0
        currentMatchIndex = next
        await selectAndEnsureLoaded(searchMatches[next].hash)
    }

    func previousMatch() async {
        guard !searchMatches.isEmpty else { return }
        let prev = currentMatchIndex.map { ($0 - 1 + searchMatches.count) % searchMatches.count } ?? 0
        currentMatchIndex = prev
        await selectAndEnsureLoaded(searchMatches[prev].hash)
    }

    func clearSearch() {
        searchQuery = ""
        clearSearchResults()
    }

    // MARK: - Commit Actions

    func copySelectedHash() {
        guard let hash = selectedHash else { return }
        let short = detailState.detail?.shortHash ?? String(hash.prefix(7))
        copyToPasteboard(hash)
        showStatus("Copied \(short)")
    }

    func openSelectedOnWeb() {
        guard let hash = selectedHash, let url = webRemote?.commit(hash) else { return }
        openURL(url)
    }

    func revertSelectedCommit() {
        guard let detail = detailState.detail, revertAvailability == .available, !isReverting else { return }
        Task {
            let confirmed = await confirmRevert(detail.subject)
            guard confirmed else { return }
            isReverting = true
            revertError = nil
            defer { isReverting = false }
            do throws(GitError) {
                let newHash = try await store.revert(repositoryID, hash: detail.hash)
                showStatus("Reverted \(detail.shortHash)")
                await load(selecting: newHash)
            } catch {
                revertError = error
            }
        }
    }

    // MARK: - Accessibility

    /// VoiceOver label per spec: "subject, author, date, branches main and origin/main, merge commit".
    func accessibilityLabel(for commit: Commit, now: Date = .now) -> String {
        var parts = [
            commit.subject,
            commit.authorName,
            HistoryPresentation.age(commit.date, now: now),
        ]
        if let refs = refsByCommit[commit.hash], !refs.isEmpty {
            let names = refs.map(\.name)
            let joined = names.count == 1 ? names[0] : names.dropLast().joined(separator: ", ") + " and " + (names.last ?? "")
            parts.append("branches \(joined)")
        }
        if commit.isMerge {
            parts.append("merge commit")
        }
        return parts.joined(separator: ", ")
    }
}
