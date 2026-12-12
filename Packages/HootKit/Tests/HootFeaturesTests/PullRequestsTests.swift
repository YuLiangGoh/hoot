import Foundation
import HootCore
import HootDesign
@testable import HootFeatures
import XCTest

/// Pull request status in the popover (Phase 20): badges, menu actions and error copy.
@MainActor
final class PullRequestsTests: XCTestCase {
    private let github = ForgeRepository(kind: .github, path: "acme/web", webURL: URL(string: "https://github.com/acme/web")!)
    private let gitlab = ForgeRepository(kind: .gitlab, path: "acme/api", webURL: URL(string: "https://gitlab.com/acme/api")!)

    private func status(
        _ state: PullRequestStore.State,
        repository: ForgeRepository? = nil,
        pushed: Bool = true
    ) -> PullRequestStore.Status {
        PullRequestStore.Status(
            target: PullRequestTarget(repository: repository ?? github, branch: "feat/login", isPushed: pushed),
            state: state,
            checkedAt: Date()
        )
    }

    private func request(
        _ state: PullRequest.State = .open,
        checks: PullRequest.Checks = .none,
        review: PullRequest.Review? = nil
    ) -> PullRequest {
        PullRequest(
            number: 128,
            title: "Fix login",
            url: URL(string: "https://github.com/acme/web/pull/128")!,
            state: state,
            checks: checks,
            review: review
        )
    }

    func testBadgeUsesTheForgesNumberingAndWords() throws {
        let badge = try XCTUnwrap(PullRequestPresentation.badge(status(.loaded(.pullRequest(request(
            checks: .failing,
            review: .changesRequested
        ))))))
        XCTAssertEqual(badge.text, "#128 · Checks failing")
        XCTAssertEqual(badge.accessibilityLabel, "Pull request 128, Fix login, checks failing, changes requested")
        XCTAssertTrue(badge.checksFailing)

        let merge = try XCTUnwrap(PullRequestPresentation.badge(status(
            .loaded(.pullRequest(request(.draft))),
            repository: gitlab
        )))
        XCTAssertEqual(merge.text, "!128 · Draft")
        XCTAssertEqual(merge.accessibilityLabel, "Merge request 128, Fix login, draft")
    }

    func testNoBadgeWhileLoadingOrWithoutAPullRequest() {
        XCTAssertNil(PullRequestPresentation.badge(nil))
        XCTAssertNil(PullRequestPresentation.badge(status(.loading)))
        XCTAssertNil(PullRequestPresentation.badge(status(.loaded(.none(isDefaultBranch: false)))))
        XCTAssertNil(PullRequestPresentation.badge(status(.failed(.cancelled))))
    }

    func testFailureShowsAnUnavailableBadgeWithTheReason() throws {
        let badge = try XCTUnwrap(PullRequestPresentation.badge(status(.failed(.tokenRejected))))
        XCTAssertEqual(badge.text, "Status unavailable")
        XCTAssertEqual(
            badge.help,
            "GitHub rejected the token. It may have expired or been revoked. "
                + "Sign in with `gh auth login`, or add a token in Settings → Accounts."
        )
        XCTAssertFalse(badge.checksFailing)
    }

    func testMenuActions() throws {
        XCTAssertEqual(
            PullRequestPresentation.menuAction(status(.loaded(.pullRequest(request(.merged))))),
            try .open(title: "Open Pull Request", url: XCTUnwrap(URL(string: "https://github.com/acme/web/pull/128")))
        )
        XCTAssertEqual(
            PullRequestPresentation.menuAction(status(.loaded(.none(isDefaultBranch: false))))?.title,
            "Create Pull Request…"
        )
        XCTAssertEqual(
            PullRequestPresentation.menuAction(status(.loaded(.none(isDefaultBranch: false)), repository: gitlab))?.url
                .absoluteString,
            "https://gitlab.com/acme/api/-/merge_requests/new?merge_request%5Bsource_branch%5D=feat/login"
        )
        XCTAssertNil(
            PullRequestPresentation.menuAction(status(.loaded(.none(isDefaultBranch: true)))),
            "the default branch takes pull requests"
        )
        XCTAssertNil(
            PullRequestPresentation.menuAction(status(.loaded(.none(isDefaultBranch: false)), pushed: false)),
            "push the branch first"
        )
        XCTAssertNil(PullRequestPresentation.menuAction(status(.failed(.unreachable))))
        XCTAssertNil(PullRequestPresentation.menuAction(status(.loading)))
    }

    /// Every error says what happened, then why or what next, without first person.
    func testErrorCopy() {
        let reset = Date(timeIntervalSince1970: 1_800_000_000)
        let errors: [ForgeError] = [
            .noToken, .tokenRejected, .ssoRequired(nil), .rateLimited(resetsAt: reset), .rateLimited(resetsAt: nil),
            .unreachable, .repositoryNotFound, .unexpected(status: 502), .unexpected(status: 200),
        ]
        for kind in ForgeKind.allCases {
            for error in errors {
                let copy = PullRequestPresentation.errorCopy(error, kind: kind, repository: "acme/web", now: reset)
                XCTAssertTrue(copy.title.contains(kind.name), "\(error): \(copy.title)")
                XCTAssertFalse(copy.message.isEmpty, "\(error)")
                for word in [" I ", " we ", " We ", "!"] {
                    XCTAssertFalse((copy.title + " " + copy.message).contains(word), "\(error): \(copy)")
                }
            }
        }
        XCTAssertTrue(PullRequestPresentation.errorCopy(.noToken, kind: .gitlab).message.contains("`glab auth login`"))
        XCTAssertTrue(
            PullRequestPresentation.errorCopy(.repositoryNotFound, kind: .github, repository: "acme/web").title
                .contains("`acme/web`")
        )
    }

    /// Colour is never the only cue: every headline has its own symbol and its own words, and uses a
    /// tone whose contrast `TokenTests` checks.
    func testEveryHeadlineHasItsOwnSymbolAndWords() {
        var symbols: Set<String> = []
        var summaries: Set<String> = []
        var count = 0
        for state in PullRequestBadgeModel.State.allCases {
            for checks in PullRequestBadgeModel.Checks.allCases {
                for review in [nil] + PullRequestBadgeModel.Review.allCases.map(Optional.some) {
                    let badge = PullRequestBadgeModel.request("#1", title: "T", state: state, checks: checks, review: review)
                    symbols.insert(badge.systemImage)
                    summaries.insert(badge.summary)
                    XCTAssertTrue(HootTone.allCases.contains(badge.tone))
                    XCTAssertEqual(badge.checksFailing, checks == .failing && (state == .open || state == .draft))
                    count += 1
                }
            }
        }
        let unavailable = PullRequestBadgeModel(content: .unavailable(reason: "x"))
        symbols.insert(unavailable.systemImage)
        summaries.insert(unavailable.summary)
        XCTAssertEqual(symbols.count, summaries.count)
        XCTAssertEqual(summaries.count, 11)
    }

    func testRowLabelMentionsFailingChecksOnly() {
        let failing = PullRequestBadgeModel.request("#128", title: "Fix login", checks: .failing)
        let row = RepoRowModel(name: "web", branch: "feat/login", pullRequest: failing)
        XCTAssertTrue(row.accessibilityLabel.contains("checks failing on pull request 128"), row.accessibilityLabel)
        let passing = RepoRowModel(
            name: "web",
            branch: "feat/login",
            pullRequest: .request("#128", title: "Fix login", checks: .passing)
        )
        XCTAssertFalse(passing.accessibilityLabel.contains("pull request"), passing.accessibilityLabel)
        let merged = RepoRowModel(
            name: "web",
            branch: "feat/login",
            pullRequest: .request("#128", title: "x", state: .merged, checks: .failing)
        )
        XCTAssertFalse(merged.accessibilityLabel.contains("checks failing"), "a merged request's checks no longer matter")
    }

    func testPopoverRowCarriesTheBadge() async throws {
        let forge = DemoLikeForge()
        let repositoryID = UUID()
        let store = PullRequestStore(
            client: forge,
            tokens: ForgeTokenProvider(cli: CLITokenReader(directories: []), store: InMemoryTokenStore(["github.com": "t"]))
        ) { _, _ in PullRequestTarget(repository: self.github, branch: "feat/login") }
        store.accounts = [.cloud(.github)]
        await store.refresh([repositoryID])
        let model = PopoverModel(store: nil)
        model.pullRequests = store
        let badge = try XCTUnwrap(model.pullRequestBadge(repositoryID))
        XCTAssertEqual(badge.text, "#7 · Approved")
        XCTAssertEqual(model.pullRequestMenuAction(repositoryID)?.title, "Open Pull Request")
    }
}

private struct DemoLikeForge: ForgeClient {
    func lookup(_: ForgeRepository, branch _: String, token _: String) async throws(ForgeError) -> ForgeLookup {
        .pullRequest(PullRequest(
            number: 7,
            title: "Seven",
            url: URL(string: "https://github.com/acme/web/pull/7")!,
            state: .open,
            checks: .passing,
            review: .approved
        ))
    }

    func verify(_: ForgeAccount, token _: String) async throws(ForgeError) -> String {
        "x"
    }
}
