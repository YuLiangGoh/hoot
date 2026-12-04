import CoreServices
import Foundation

/// Watches a repository's folders with FSEvents and calls `onChange` once a burst of relevant
/// changes settles (trailing debounce, 400 ms by default).
///
/// Continuous churn (a build writing files for a minute) still triggers a refresh at least every
/// `maxDelay`, so the row doesn't freeze.
public final class FileWatcher: @unchecked Sendable {
    // @unchecked: all mutable state is only touched on `queue`.

    public let paths: [URL]
    private let filter: WatchFilter
    private let debounce: DispatchTimeInterval
    private let maxDelay: TimeInterval
    private let onChange: @Sendable () -> Void
    private let queue = DispatchQueue(label: "io.github.yulianggoh.hoot.file-watcher")
    private var stream: FSEventStreamRef?
    private var pending: DispatchWorkItem?
    private var burstStart: Date?

    public init(
        paths: [URL],
        gitDirectory: URL?,
        debounce: DispatchTimeInterval = .milliseconds(400),
        maxDelay: TimeInterval = 2,
        onChange: @escaping @Sendable () -> Void
    ) {
        self.paths = paths
        filter = WatchFilter(gitDirectory: gitDirectory.map { realPath($0.path) })
        self.debounce = debounce
        self.maxDelay = maxDelay
        self.onChange = onChange
    }

    deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }

    /// Starts watching. Returns `false` if FSEvents refused (e.g. the folder is gone).
    @discardableResult
    public func start() -> Bool {
        queue.sync {
            guard stream == nil else { return true }
            var context = FSEventStreamContext(
                version: 0,
                info: Unmanaged.passUnretained(self).toOpaque(),
                retain: nil,
                release: nil,
                copyDescription: nil
            )
            let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot
                | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagUseCFTypes
            guard let created = FSEventStreamCreate(
                kCFAllocatorDefault,
                fileWatcherCallback,
                &context,
                paths.map(\.path) as CFArray,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                0.05,
                FSEventStreamCreateFlags(flags)
            ) else { return false }
            FSEventStreamSetDispatchQueue(created, queue)
            guard FSEventStreamStart(created) else {
                FSEventStreamInvalidate(created)
                FSEventStreamRelease(created)
                return false
            }
            stream = created
            return true
        }
    }

    public func stop() {
        queue.sync {
            pending?.cancel()
            pending = nil
            guard let stream else { return }
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
    }

    /// Called on `queue` by FSEvents.
    fileprivate func received(paths: [String], flags: [FSEventStreamEventFlags]) {
        let rootChanged = flags.contains { $0 & FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged) != 0 }
        guard rootChanged || paths.contains(where: filter.isRelevant) else { return }

        let now = Date()
        let start = burstStart ?? now
        burstStart = start
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.burstStart = nil
            self?.pending = nil
            self?.onChange()
        }
        pending = work
        if now.timeIntervalSince(start) >= maxDelay {
            queue.async(execute: work)
        } else {
            queue.asyncAfter(deadline: .now() + debounce, execute: work)
        }
    }
}

// The parameters are fixed by FSEvents' C callback type (FSEventStreamCallback).
// swiftlint:disable:next function_parameter_count
private func fileWatcherCallback(
    _: ConstFSEventStreamRef,
    _ info: UnsafeMutableRawPointer?,
    _ count: Int,
    _ eventPaths: UnsafeMutableRawPointer,
    _ eventFlags: UnsafePointer<FSEventStreamEventFlags>,
    _: UnsafePointer<FSEventStreamEventId>
) {
    guard let info else { return }
    let watcher = Unmanaged<FileWatcher>.fromOpaque(info).takeUnretainedValue()
    let paths = unsafeBitCast(eventPaths, to: NSArray.self) as? [String] ?? []
    let flags = Array(UnsafeBufferPointer(start: eventFlags, count: count))
    watcher.received(paths: paths, flags: flags)
}

/// Decides which file events should refresh a repository.
///
/// Everything in the working tree counts. Inside `.git`, only files that change what Hoot shows:
/// `HEAD`, `index`, refs, and the markers of an unfinished merge or rebase. Git touches lots of other
/// files there (objects, logs, `FETCH_HEAD`), and reacting to those would refresh in a loop.
public struct WatchFilter: Sendable {
    /// Real path (symlinks resolved, as FSEvents reports them) of the `.git` directory.
    public let gitDirectory: String?

    static let gitFiles: Set<String> = [
        "HEAD", "index", "packed-refs",
        "MERGE_HEAD", "CHERRY_PICK_HEAD", "REVERT_HEAD", "REBASE_HEAD", "BISECT_LOG",
    ]
    static let gitFolders = ["refs/", "rebase-merge", "rebase-apply"]

    public init(gitDirectory: String?) {
        self.gitDirectory = gitDirectory
    }

    public func isRelevant(_ path: String) -> Bool {
        guard let gitDirectory else { return !path.split(separator: "/").contains(".git") }
        guard path.hasPrefix(gitDirectory + "/") else { return path != gitDirectory }
        let inside = String(path.dropFirst(gitDirectory.count + 1))
        return Self.gitFiles.contains(inside) || Self.gitFolders.contains { inside.hasPrefix($0) }
    }
}

/// The path with symlinks resolved, matching what FSEvents reports (e.g. `/var` → `/private/var`).
/// `URL.resolvingSymlinksInPath()` can't be used: it maps `/private/var` back to `/var`.
public func realPath(_ path: String) -> String {
    guard let resolved = realpath(path, nil) else { return path }
    defer { free(resolved) }
    return String(cString: resolved)
}
