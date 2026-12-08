import Foundation
@testable import HootGit
import HootTestSupport
import XCTest

final class GitRepositoryIncomingTests: XCTestCase {
    private var fixture: GitFixture!

    override func setUpWithError() throws {
        fixture = try GitFixture()
    }

    override func tearDown() {
        fixture = nil
    }

    func testIncomingListsRemoteCommitsAfterFetch() async throws {
        let (remote, clone) = try await fixture.makeRemoteAndClone()
        let teammate = try await fixture.makeTeammate(of: remote)
        for index in 1 ... 3 {
            try fixture.write("remote \(index)\n", to: "r\(index).txt", in: teammate)
            try await fixture.commitAll("Remote \(index)", in: teammate)
        }
        try await fixture.git(["push", "-q"], in: teammate)
        let repo = try await fixture.open(clone)
        try await repo.fetch()

        let incoming = try await repo.incoming()
        XCTAssertEqual(incoming.commits.map(\.subject), ["Remote 3", "Remote 2", "Remote 1"])
        XCTAssertEqual(incoming.totalCount, 3)
        XCTAssertEqual(incoming.upstream, "origin/main")
        XCTAssertEqual(incoming.commits.map(\.isPushed), [true, true, true])
        let remoteHead = try await fixture.git(["rev-parse", "origin/main"], in: clone)
        XCTAssertEqual(incoming.upstreamCommit, remoteHead)
    }

    func testIncomingDivergedExcludesLocalCommitsAndReadsPullBehavior() async throws {
        let (remote, clone) = try await fixture.makeRemoteAndClone()
        let teammate = try await fixture.makeTeammate(of: remote)
        for index in 1 ... 2 {
            try fixture.write("remote \(index)\n", to: "r\(index).txt", in: teammate)
            try await fixture.commitAll("Teammate \(index)", in: teammate)
        }
        try await fixture.git(["push", "-q"], in: teammate)

        try fixture.write("local\n", to: "local.txt", in: clone)
        try await fixture.commitAll("Local work", in: clone)

        let repo = try await fixture.open(clone)
        try await repo.fetch()

        let incoming = try await repo.incoming()
        XCTAssertEqual(incoming.commits.map(\.subject), ["Teammate 2", "Teammate 1"])
        XCTAssertEqual(incoming.totalCount, 2)

        var behavior = await repo.pullBehavior()
        XCTAssertEqual(behavior, .unset)
        try await fixture.git(["config", "pull.rebase", "false"], in: clone)
        behavior = await repo.pullBehavior()
        XCTAssertEqual(behavior, .merge)
        try await fixture.git(["config", "pull.rebase", "true"], in: clone)
        behavior = await repo.pullBehavior()
        XCTAssertEqual(behavior, .rebase)
        try await fixture.git(["config", "pull.rebase", "merges"], in: clone)
        behavior = await repo.pullBehavior()
        XCTAssertEqual(behavior, .rebase)
        try await fixture.git(["config", "branch.main.rebase", "false"], in: clone)
        behavior = await repo.pullBehavior()
        XCTAssertEqual(behavior, .merge)
    }

    func testIncomingClearsAfterPull() async throws {
        let (remote, clone) = try await fixture.makeRemoteAndClone()
        let teammate = try await fixture.makeTeammate(of: remote)
        try fixture.write("remote\n", to: "r.txt", in: teammate)
        try await fixture.commitAll("Teammate change", in: teammate)
        try await fixture.git(["push", "-q"], in: teammate)

        let repo = try await fixture.open(clone)
        try await repo.fetch()
        let beforePull = try await repo.incoming()
        XCTAssertEqual(beforePull.commits.count, 1)

        try await repo.pull()
        let afterPull = try await repo.incoming()
        XCTAssertEqual(afterPull.commits, [])
        XCTAssertEqual(afterPull.totalCount, 0)
    }

    func testIncomingCapsAtLimitAndReportsTotalCount() async throws {
        let (remote, clone) = try await fixture.makeRemoteAndClone()
        let teammate = try await fixture.makeTeammate(of: remote)
        for index in 1 ... 25 {
            try fixture.write("\(index)\n", to: "f.txt", in: teammate)
            try await fixture.commitAll("Remote \(index)", in: teammate)
        }
        try await fixture.git(["push", "-q"], in: teammate)

        let repo = try await fixture.open(clone)
        try await repo.fetch()
        let incoming = try await repo.incoming(limit: 20)
        XCTAssertEqual(incoming.commits.count, 20)
        XCTAssertEqual(incoming.totalCount, 25)
        XCTAssertEqual(incoming.commits.first?.subject, "Remote 25")
    }

    func testIncomingWithoutUpstreamIsEmpty() async throws {
        let dir = try await fixture.makeRepo()
        let repo = try await fixture.open(dir)
        let incoming = try await repo.incoming()
        XCTAssertEqual(incoming.commits, [])
        XCTAssertEqual(incoming.totalCount, 0)
        XCTAssertNil(incoming.upstream)
    }
}
