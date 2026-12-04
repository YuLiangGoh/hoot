import Foundation

/// Finds Git repositories under a folder the user picked (Settings → Scan folder…).
public enum RepositoryScanner {
    /// Folders that are big, never hold repositories the user means, or both.
    public static let skippedFolderNames: Set<String> = ["node_modules", ".build", "Pods", "DerivedData"]

    /// Repository roots under `folder`, at most `maxDepth` levels below it, sorted by path.
    ///
    /// A folder with a `.git` entry (directory, or file for worktrees) is a repository; the scan
    /// doesn't look inside it, so submodules and vendored repositories aren't added separately.
    /// Hidden folders and packages (`.app` and similar bundles) are skipped.
    public static func scan(_ folder: URL, maxDepth: Int = 4) -> [URL] {
        var found: [URL] = []
        visit(folder.standardizedFileURL, depth: 0, maxDepth: maxDepth, into: &found)
        return found.sorted { $0.path < $1.path }
    }

    private static func visit(_ folder: URL, depth: Int, maxDepth: Int, into found: inout [URL]) {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: folder.appendingPathComponent(".git").path) {
            found.append(folder)
            return
        }
        guard depth < maxDepth else { return }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
        guard let children = try? fileManager.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return }
        for child in children {
            guard let values = try? child.resourceValues(forKeys: Set(keys)),
                  values.isDirectory == true,
                  values.isPackage != true,
                  values.isSymbolicLink != true, // avoids loops and double-counting
                  !skippedFolderNames.contains(child.lastPathComponent)
            else { continue }
            visit(child, depth: depth + 1, maxDepth: maxDepth, into: &found)
        }
    }
}
