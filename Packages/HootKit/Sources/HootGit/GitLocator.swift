import Foundation

/// Finds the `git` executable.
///
/// GUI apps launched from Finder or at login do not inherit the user's shell `PATH`,
/// so Hoot never relies on `PATH`. It checks a fixed list of locations instead.
public enum GitLocator {
    /// Locations checked, in order, after any user-configured path.
    public static let defaultCandidates: [String] = [
        "/opt/homebrew/bin/git", // Homebrew, Apple silicon
        "/usr/local/bin/git", // Homebrew, Intel / manual installs
        "/usr/bin/git", // Xcode / Command Line Tools shim
    ]

    /// Returns the first executable `git` found.
    ///
    /// - Parameters:
    ///   - preferredPath: A user-configured path from Settings, checked first.
    ///   - candidates: Fallback locations.
    ///   - isUsable: Injected for tests. Defaults to an executable-file check that
    ///     also refuses the `/usr/bin/git` shim when no developer tools are installed,
    ///     because running the shim would pop up the "install developer tools" dialog.
    public static func locate(
        preferredPath: String? = nil,
        candidates: [String] = defaultCandidates,
        isUsable: (String) -> Bool = GitLocator.isUsableExecutable
    ) -> URL? {
        let paths = [preferredPath].compactMap(\.self) + candidates
        return paths.first(where: isUsable).map { URL(fileURLWithPath: $0) }
    }

    public static func isUsableExecutable(_ path: String) -> Bool {
        let fileManager = FileManager.default
        guard fileManager.isExecutableFile(atPath: path) else { return false }
        if path == "/usr/bin/git" {
            return developerToolsInstalled(fileManager: fileManager)
        }
        return true
    }

    /// `/usr/bin/git` is only a shim. It works when Xcode or the Command Line Tools are installed.
    static func developerToolsInstalled(fileManager: FileManager) -> Bool {
        fileManager.fileExists(atPath: "/Library/Developer/CommandLineTools/usr/bin/git")
            || fileManager.fileExists(atPath: "/Applications/Xcode.app/Contents/Developer/usr/bin/git")
            || (try? fileManager.destinationOfSymbolicLink(atPath: "/var/db/xcode_select_link")) != nil
    }
}
