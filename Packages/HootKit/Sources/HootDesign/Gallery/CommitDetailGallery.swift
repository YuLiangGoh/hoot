import SwiftUI

/// The side panel's commit detail (Phase 12): header, message, people and files; a merge; a file's
/// diff with the way back; Revert unavailable, and a revert that failed.
struct CommitDetailGallery: View {
    static let detail = CommitDetailModel(
        shortHash: "4e1f2a9",
        subject: "Return 404 when a user doesn’t exist",
        body: "loadUser used to hand back undefined, which the route sent as an empty 200.\n\n"
            + "It now throws NotFound, and the error handler turns that into a 404.",
        author: "Ada Lovelace",
        authorEmail: "ada@example.com",
        date: "7 Dec 2026 at 14:03",
        committer: "Committed by Grace Hopper on 8 Dec 2026 at 09:12",
        files: [
            FileRowModel(path: "src/routes/user.ts", status: .modified, additions: 3, deletions: 2),
            FileRowModel(path: "src/errors.ts", status: .added, additions: 12, deletions: 0),
            FileRowModel(
                path: "docs/guides/errors.md",
                status: .renamed,
                additions: 4,
                deletions: 1,
                note: "from docs/errors.md"
            ),
            FileRowModel(path: "assets/404.png", status: .modified),
            FileRowModel(path: "src/legacy/notFound.js", status: .deleted, additions: 0, deletions: 18),
        ]
    )

    static let merge = CommitDetailModel(
        shortHash: "9b0c7d1",
        subject: "Merge branch 'feature/errors' into main",
        author: "Hoot Demo",
        date: "6 Dec 2026 at 18:40",
        mergeNote: "Merge of feature/errors into main",
        isPushed: false,
        files: [FileRowModel(path: "src/errors.ts", status: .added, additions: 12, deletions: 0)],
        moreFiles: 0
    )

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Caption(
                "Header (Copy, Open on GitHub, Revert…, Close) · subject and body · author, date, "
                    + "and the committer when someone else committed it · files, the second one focused",
                first: true
            )
            VStack(spacing: 0) {
                CommitHeader(
                    shortHash: Self.detail.shortHash, isPushed: true, webName: "GitHub", revert: .available,
                    onCopy: {}, onOpenWeb: {}, onRevert: {}, onClose: {}
                )
                Divider().overlay(HootColor.separator)
                CommitDetailView(Self.detail, focusRequests: 1, focusedFile: "src/errors.ts")
                    .frame(height: 330)
            }
            .hootGlass(.raised, cornerRadius: HootRadius.md)
            Caption("A merge, not pushed: Revert isn’t offered · no web page for this remote")
            VStack(spacing: 0) {
                CommitHeader(
                    shortHash: Self.merge.shortHash, isPushed: false, webName: nil, revert: .hidden,
                    onCopy: {}, onOpenWeb: {}, onRevert: {}, onClose: {}
                )
                Divider().overlay(HootColor.separator)
                CommitDetailView(Self.merge)
                    .frame(height: 150)
            }
            .hootGlass(.raised, cornerRadius: HootRadius.md)
            Caption("Revert unavailable while a merge is unfinished (the reason is its tooltip) · a revert that failed")
            VStack(spacing: 0) {
                CommitHeader(
                    shortHash: "1a2b3c4", isPushed: true, webName: "GitLab",
                    revert: .unavailable(reason: "A merge is in progress. Finish or abort it first."),
                    onCopy: {}, onOpenWeb: {}, onRevert: {}, onClose: {}
                )
                Divider().overlay(HootColor.separator)
                CommitDetailView(
                    CommitDetailModel(
                        shortHash: "1a2b3c4", subject: "Bump the cache size", author: "Hoot Demo", date: "5 Dec 2026 at 10:00",
                        files: [FileRowModel(path: "src/cache.ts", status: .modified, additions: 1, deletions: 1)]
                    ),
                    notice: {
                        InlineFeedback(
                            .error,
                            title: "Couldn’t revert the commit",
                            message: "Reverting would overwrite your uncommitted changes in `src/cache.ts`. "
                                + "Commit or discard them first."
                        )
                    }
                )
                .frame(height: 210)
            }
            .hootGlass(.raised, cornerRadius: HootRadius.md)
            Caption("A file of the commit: back to the commit, and Close closes the panel")
            DiffHeader(
                path: "src/routes/user.ts", status: .modified, additions: 3, deletions: 2,
                openTargets: [], onOpen: { _ in }, onClose: {}, back: (label: "Back to Commit 4e1f2a9", action: {})
            )
            .hootGlass(.raised, cornerRadius: HootRadius.md)
        }
    }
}
