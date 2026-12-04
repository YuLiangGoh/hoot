import Foundation
@testable import HootCore
import HootTestSupport
import XCTest

final class RepositoryPersistenceTests: XCTestCase {
    private var fixture: GitFixture!

    override func setUpWithError() throws {
        fixture = try GitFixture()
    }

    private var persistence: RepositoryPersistence {
        RepositoryPersistence(fileURL: fixture.url("support").appendingPathComponent("Hoot/repositories.json"))
    }

    func testMissingFileIsEmpty() {
        XCTAssertEqual(persistence.load(), [])
    }

    func testRoundTrip() throws {
        let repositories = [
            Repository(path: URL(fileURLWithPath: "/code/app")),
            Repository(path: URL(fileURLWithPath: "/code/my lib"), displayName: "Library", isPinned: true),
        ]
        try persistence.save(repositories)
        XCTAssertEqual(persistence.load(), repositories)
        XCTAssertEqual(repositories[0].displayName, "app")
    }

    func testUnreadableFileIsMovedAsideNotOverwritten() throws {
        let file = persistence.fileURL
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "{ not json".write(to: file, atomically: true, encoding: .utf8)

        XCTAssertEqual(persistence.load(), [])
        let siblings = try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path)
        XCTAssertEqual(siblings.count, 1)
        XCTAssertTrue(try XCTUnwrap(siblings.first).hasPrefix("repositories.json.unreadable-"))
    }
}

final class RepositoryScannerTests: XCTestCase {
    func testFindsRepositoriesWithinDepthAndSkipsNoise() async throws {
        let fixture = try GitFixture()
        let code = fixture.url("code")
        let make = { (relative: String) async throws in
            _ = try await fixture.makeRepo("code/\(relative)", initialCommit: false)
        }
        try await make("app")
        try await make("clients/acme/web")
        try await make("a/b/c/four-deep")
        try await make("a/b/c/d/five-deep")
        try await make("node_modules/pkg")
        try await make(".hidden/repo")
        try await make("app/vendor/nested") // inside a repository: not added separately
        // A worktree has a `.git` file rather than a folder.
        try fixture.write("gitdir: /elsewhere\n", to: "code/worktree/.git", in: fixture.base)

        let prefix = realPath(code.path) + "/"
        let found = RepositoryScanner.scan(code).map { String(realPath($0.path).dropFirst(prefix.count)) }
        XCTAssertEqual(found, ["a/b/c/four-deep", "app", "clients/acme/web", "worktree"])
    }

    func testFolderThatIsARepository() async throws {
        let fixture = try GitFixture()
        let repo = try await fixture.makeRepo()
        XCTAssertEqual(RepositoryScanner.scan(repo).map(\.lastPathComponent), ["repo"])
    }
}
