@testable import HootGit
import XCTest

/// Remote URLs to commit pages, one row per form (Phase 12).
final class RemoteWebURLTests: XCTestCase {
    func testEveryForm() {
        let hash = "a1b2c3d"
        let table: [(remote: String, commit: String?)] = [
            // GitHub
            ("git@github.com:owner/repo.git", "https://github.com/owner/repo/commit/a1b2c3d"),
            ("git@github.com:owner/repo", "https://github.com/owner/repo/commit/a1b2c3d"),
            ("github.com:owner/repo.git", "https://github.com/owner/repo/commit/a1b2c3d"),
            ("ssh://git@github.com/owner/repo.git", "https://github.com/owner/repo/commit/a1b2c3d"),
            ("ssh://git@ssh.github.com:443/owner/repo.git", "https://github.com/owner/repo/commit/a1b2c3d"),
            ("git+ssh://git@github.com/owner/repo.git", "https://github.com/owner/repo/commit/a1b2c3d"),
            ("https://github.com/owner/repo.git", "https://github.com/owner/repo/commit/a1b2c3d"),
            ("https://github.com/owner/repo", "https://github.com/owner/repo/commit/a1b2c3d"),
            ("https://github.com/owner/repo/", "https://github.com/owner/repo/commit/a1b2c3d"),
            ("https://user:token@github.com/owner/repo.git", "https://github.com/owner/repo/commit/a1b2c3d"),
            ("HTTPS://GitHub.com/Owner/Repo.git", "https://github.com/Owner/Repo/commit/a1b2c3d"),
            ("git://github.com/owner/repo.git", "https://github.com/owner/repo/commit/a1b2c3d"),
            ("git@github.com-work:owner/repo.git", "https://github.com/owner/repo/commit/a1b2c3d"),
            ("  git@github.com:owner/repo.git\n", "https://github.com/owner/repo/commit/a1b2c3d"),
            // GitLab, hosted and self-hosted, with subgroups
            ("git@gitlab.com:group/repo.git", "https://gitlab.com/group/repo/-/commit/a1b2c3d"),
            ("https://gitlab.com/group/sub/repo.git", "https://gitlab.com/group/sub/repo/-/commit/a1b2c3d"),
            ("ssh://git@gitlab.example.com:2222/group/repo.git", "https://gitlab.example.com/group/repo/-/commit/a1b2c3d"),
            ("https://gitlab.example.com:8443/group/repo.git", "https://gitlab.example.com:8443/group/repo/-/commit/a1b2c3d"),
            ("http://gitlab.internal/group/repo.git", "http://gitlab.internal/group/repo/-/commit/a1b2c3d"),
            ("git@gitlab-ce.corp.example:team/repo.git", "https://gitlab-ce.corp.example/team/repo/-/commit/a1b2c3d"),
            // Bitbucket
            ("git@bitbucket.org:team/repo.git", "https://bitbucket.org/team/repo/commits/a1b2c3d"),
            ("https://someone@bitbucket.org/team/repo.git", "https://bitbucket.org/team/repo/commits/a1b2c3d"),
            // Anything else: no button
            ("git@example.com:owner/repo.git", nil),
            ("https://git.sr.ht/~owner/repo", nil),
            ("https://dev.azure.com/org/project/_git/repo", nil),
            ("/Users/me/remotes/repo.git", nil),
            ("../repo.git", nil),
            ("file:///Users/me/remotes/repo.git", nil),
            ("C:/repo", nil),
            ("git@github.com:repo.git", nil),
            ("https://github.com/", nil),
            ("", nil),
        ]
        for row in table {
            XCTAssertEqual(RemoteWebURL(remoteURL: row.remote)?.commit(hash).absoluteString, row.commit, row.remote)
        }
    }

    func testHostNames() {
        XCTAssertEqual(RemoteWebURL(remoteURL: "git@github.com:o/r.git")?.host.name, "GitHub")
        XCTAssertEqual(RemoteWebURL(remoteURL: "git@gitlab.com:o/r.git")?.host.name, "GitLab")
        XCTAssertEqual(RemoteWebURL(remoteURL: "git@bitbucket.org:o/r.git")?.host.name, "Bitbucket")
    }

    func testMergeDescriptions() {
        let parents = ["1111111aaaa", "2222222bbbb"]
        let table: [(String, String)] = [
            ("Merge branch 'feature/x' into main", "Merge of feature/x into main"),
            ("Merge branch 'feature/x'", "Merge of feature/x"),
            ("Merge remote-tracking branch 'origin/main' into feature", "Merge of origin/main into feature"),
            ("Merge branch 'main' of github.com:owner/repo into main", "Merge of main into main"),
            ("Merge pull request #12 from owner/feature-x", "Merge of owner/feature-x (pull request #12)"),
            ("Merge tag 'v1.2'", "Merge of v1.2"),
            ("Merge branches 'a' and 'b' into main", "Merge of a and b into main"),
            ("Combine the two lines of work", "Merge of 2222222 into 1111111"),
        ]
        for (subject, expected) in table {
            XCTAssertEqual(CommitDetail.mergeDescription(subject: subject, parents: parents), expected, subject)
        }
    }
}
