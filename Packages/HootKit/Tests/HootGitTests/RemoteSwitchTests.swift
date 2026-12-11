import Foundation
@testable import HootGit
import HootTestSupport
import XCTest

/// Use SSH for Pushing and Pulling…: the remote's URL, its SSH form, and a switch that's checked
/// with `git ls-remote` and undone when the new URL doesn't work. Real Git against local remotes.
final class RemoteSwitchTests: XCTestCase {
    private var fixture: GitFixture!

    override func setUpWithError() throws {
        fixture = try GitFixture()
    }

    override func tearDown() {
        fixture = nil
    }

    func testHTTPSURLsHaveAnSSHForm() {
        let cases: [(String, String?)] = [
            ("https://github.com/YuLiangGoh/hoot.git", "git@github.com:YuLiangGoh/hoot.git"),
            ("https://github.com/YuLiangGoh/ze-australia-trip", "git@github.com:YuLiangGoh/ze-australia-trip.git"),
            (
                "https://alphline.myqnapcloud.com:333/accenture/omc/omc-mobile.git",
                "git@alphline.myqnapcloud.com:accenture/omc/omc-mobile.git"
            ),
            ("https://zach:secret@git.example.com/group/repo.git", "git@git.example.com:group/repo.git"),
            ("git@github.com:YuLiangGoh/hoot.git", nil),
            ("ssh://git@git.example.com:2222/group/repo.git", nil),
            ("https://github.com/", nil),
        ]
        for (url, expected) in cases {
            XCTAssertEqual(TrackedRemote(name: "origin", url: url).sshURL, expected, url)
        }
        XCTAssertEqual(TrackedRemote(name: "origin", url: "https://Git.Example.com:8443/a/b").hostname, "git.example.com")
    }

    func testTheTrackedRemoteIsTheConfiguredURL() async throws {
        let (remote, clone) = try await fixture.makeRemoteAndClone()
        let repo = try await fixture.open(clone)
        let tracked = await repo.trackedRemote()
        XCTAssertEqual(tracked?.name, "origin")
        XCTAssertEqual(tracked.map { URL(fileURLWithPath: $0.url).standardizedFileURL.path }, remote.standardizedFileURL.path)
    }

    func testAWorkingURLIsKept() async throws {
        let (remote, clone) = try await fixture.makeRemoteAndClone()
        let moved = fixture.url("moved.git")
        try FileManager.default.copyItem(at: remote, to: moved)
        let repo = try await fixture.open(clone)
        let found = await repo.trackedRemote()
        let tracked = try XCTUnwrap(found)
        try await repo.switchRemote(tracked, to: moved.path)
        let url = try await fixture.git(["config", "--get", "remote.origin.url"], in: clone)
        XCTAssertEqual(url.trimmingCharacters(in: .whitespacesAndNewlines), moved.path)
    }

    func testAURLThatDoesntWorkIsUndone() async throws {
        let (_, clone) = try await fixture.makeRemoteAndClone()
        let repo = try await fixture.open(clone)
        let found = await repo.trackedRemote()
        let tracked = try XCTUnwrap(found)
        try await fixture.git(["remote", "set-url", "--push", "origin", tracked.url], in: clone)
        do {
            try await repo.switchRemote(tracked, to: fixture.url("nowhere.git").path)
            XCTFail("A remote that doesn't exist was kept")
        } catch {}
        let url = try await fixture.git(["config", "--get", "remote.origin.url"], in: clone)
        let push = try await fixture.git(["config", "--get", "remote.origin.pushurl"], in: clone)
        XCTAssertEqual(url.trimmingCharacters(in: .whitespacesAndNewlines), tracked.url)
        XCTAssertEqual(push.trimmingCharacters(in: .whitespacesAndNewlines), tracked.url, "The push URL is put back too")
    }

    func testAPushURLOnTheSameAddressMovesWithIt() async throws {
        let (remote, clone) = try await fixture.makeRemoteAndClone()
        let moved = fixture.url("moved.git")
        try FileManager.default.copyItem(at: remote, to: moved)
        let repo = try await fixture.open(clone)
        let found = await repo.trackedRemote()
        let tracked = try XCTUnwrap(found)
        try await fixture.git(["remote", "set-url", "--push", "origin", tracked.url], in: clone)
        try await repo.switchRemote(tracked, to: moved.path)
        let push = try await fixture.git(["config", "--get", "remote.origin.pushurl"], in: clone)
        XCTAssertEqual(push.trimmingCharacters(in: .whitespacesAndNewlines), moved.path)
    }
}
