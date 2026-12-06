import Foundation
import HootGit

public extension RepositoryStore {
    // MARK: - Adding and removing

    /// Adds the repository containing `url` (any folder inside it). Adding one that's already
    /// in the list returns the existing entry.
    @discardableResult
    func add(_ url: URL) async throws(GitError) -> Repository {
        let root: URL
        do {
            root = try await GitRepository.open(at: url, runner: runner).root
        } catch let error as GitError {
            throw error
        } catch {
            throw GitError(kind: .unknown, output: String(describing: error))
        }
        let key = realPath(root.path)
        if let existing = items.first(where: { realPath($0.repository.path.path) == key }) {
            return existing.repository
        }
        let repository = Repository(path: root)
        items.append(RepoItem(repository: repository))
        monitors[repository.id] = RepositoryMonitor(path: root, runner: runner)
        save()
        await refresh(repository.id)
        return repository
    }

    struct ScanOutcome: Sendable, Equatable {
        /// Newly added repositories.
        public var added: [Repository]
        /// Repositories found that were already in the list.
        public var alreadyAdded: Int
        /// Folders with a `.git` entry that Git couldn't open.
        public var failed: [URL]

        public init(added: [Repository], alreadyAdded: Int, failed: [URL]) {
            self.added = added
            self.alreadyAdded = alreadyAdded
            self.failed = failed
        }
    }

    /// Adds every repository found under `folder` (Settings → Scan folder…).
    func addRepositories(in folder: URL) async -> ScanOutcome {
        let found = await Task.detached { RepositoryScanner.scan(folder) }.value
        var outcome = ScanOutcome(added: [], alreadyAdded: 0, failed: [])
        for url in found {
            let countBefore = items.count
            do {
                let repository = try await add(url)
                if items.count > countBefore {
                    outcome.added.append(repository)
                } else {
                    outcome.alreadyAdded += 1
                }
            } catch {
                outcome.failed.append(url)
            }
        }
        return outcome
    }

    /// Points an existing entry at the folder it moved to (the row's Locate…). Keeps its place and id.
    /// Throws if `url` isn't inside a Git repository, or if that repository is already in the list.
    func relocate(_ id: UUID, to url: URL) async throws(GitError) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let root: URL
        do {
            root = try await GitRepository.open(at: url, runner: runner).root
        } catch let error as GitError {
            throw error
        } catch {
            throw GitError(kind: .unknown, output: String(describing: error))
        }
        let key = realPath(root.path)
        if items.contains(where: { $0.id != id && realPath($0.repository.path.path) == key }) {
            throw GitError(kind: .unknown, output: "\(root.path) is already in Hoot.")
        }
        watchers.removeValue(forKey: id)?.stop()
        let old = items[index].repository
        let renamed = old.displayName == old.path.lastPathComponent
        items[index].repository.path = root
        if renamed {
            items[index].repository.displayName = root.lastPathComponent
        }
        items[index].snapshot = RepoSnapshot()
        monitors[id] = RepositoryMonitor(path: root, runner: runner)
        save()
        await refresh(id)
    }

    /// Pins the repository to the top of its tier (R1), or unpins it, and saves the list.
    func setPinned(_ id: UUID, _ isPinned: Bool) {
        guard let index = items.firstIndex(where: { $0.id == id }),
              items[index].repository.isPinned != isPinned else { return }
        items[index].repository.isPinned = isPinned
        save()
    }

    /// Removes the repository from Hoot. Nothing on disk changes.
    func remove(_ id: UUID) {
        watchers.removeValue(forKey: id)?.stop()
        monitors.removeValue(forKey: id)
        items.removeAll { $0.id == id }
        save()
    }
}
