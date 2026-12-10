import Foundation

/// Fetching several repositories, and background fetches reporting how each repository's
/// incoming count moved, for new-commit notifications (Phase 17). Fetches you start (Refresh,
/// Fetch) don't report.
extension RepositoryStore {
    /// Fetches `ids`, at most 4 at a time, top of the list first. Failures are recorded on each row.
    func fetchLimited(_ ids: [UUID]) async {
        let rank = Dictionary(uniqueKeysWithValues: displayOrder.enumerated().map { ($1, $0) })
        let ordered = ids.sorted { rank[$0, default: .max] < rank[$1, default: .max] }
        await withTaskGroup(of: Void.self) { group in
            for (index, id) in ordered.enumerated() {
                if index >= 4 {
                    await group.next()
                }
                group.addTask { try? await self.fetch(id) }
            }
        }
    }

    /// Fetches `ids` and reports how each one's incoming count moved to `onBackgroundFetch`.
    func fetchInBackground(_ ids: [UUID]) async {
        guard !ids.isEmpty else { return }
        let before = Dictionary(uniqueKeysWithValues: ids.compactMap { id in item(id).map { (id, $0.snapshot.behind) } })
        await fetchLimited(ids)
        let results = ids.compactMap { id -> FetchedBehind? in
            guard let item = item(id), let before = before[id] else { return nil }
            return FetchedBehind(
                id: id,
                name: item.repository.displayName,
                upstream: item.snapshot.status?.branch.upstream,
                before: before,
                after: item.snapshot.behind,
                groupSetting: notifiesAboutNewCommits(for: id)
            )
        }
        onBackgroundFetch?(results)
    }

    #if DEBUG
        /// Runs one background fetch of every repository now, as auto-fetch would (`-HootDemoNewCommits`).
        public func fetchAllInBackgroundNow() async {
            await fetchInBackground(items.filter { $0.snapshot.refreshError == nil }.map(\.id))
        }
    #endif

    private func item(_ id: UUID) -> RepoItem? {
        items.first { $0.id == id }
    }
}
