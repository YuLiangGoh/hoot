import SwiftUI

/// What the pull request badge shows (Phase 20). Built by the feature layer from the forge's answer.
public struct PullRequestBadgeModel: Sendable, Equatable {
    public enum State: String, Sendable, CaseIterable {
        case open, draft, merged, closed
    }

    public enum Checks: String, Sendable, CaseIterable {
        case passing, failing, running, none
    }

    public enum Review: String, Sendable, CaseIterable {
        case approved, changesRequested, reviewRequired
    }

    public enum Content: Sendable, Equatable {
        /// `number` as the forge writes it: "#128" on GitHub, "!42" on GitLab.
        case request(number: String, title: String, state: State, checks: Checks, review: Review?)
        /// The forge couldn't be asked. `reason` says what, why and what next, for the tooltip.
        case unavailable(reason: String)
    }

    /// "pull request" or "merge request", the forge's own word.
    public var noun: String
    public var content: Content

    public init(noun: String = "pull request", content: Content) {
        self.noun = noun
        self.content = content
    }

    /// Shorthand for a pull request.
    public static func request(
        _ number: String,
        title: String,
        state: State = .open,
        checks: Checks = .none,
        review: Review? = nil,
        noun: String = "pull request"
    ) -> PullRequestBadgeModel {
        PullRequestBadgeModel(
            noun: noun,
            content: .request(number: number, title: title, state: state, checks: checks, review: review)
        )
    }

    /// The one thing worth knowing first: what's finished, then what's broken, then what's
    /// waiting, then what's fine.
    enum Headline: CaseIterable {
        case merged, closed, checksFailing, changesRequested, draft, checksRunning, reviewRequired, approved, checksPassing,
             open, unavailable

        var summary: String {
            switch self {
            case .merged: "Merged"
            case .closed: "Closed"
            case .checksFailing: "Checks failing"
            case .changesRequested: "Changes requested"
            case .draft: "Draft"
            case .checksRunning: "Checks running"
            case .reviewRequired: "Review required"
            case .approved: "Approved"
            case .checksPassing: "Checks passing"
            case .open: "Open"
            case .unavailable: "Status unavailable"
            }
        }

        /// A symbol for every headline, so colour is never the only cue.
        var systemImage: String {
            switch self {
            case .merged: "arrow.triangle.merge"
            case .closed: "xmark.circle"
            case .checksFailing: "xmark.circle.fill"
            case .changesRequested: "exclamationmark.bubble.fill"
            case .draft: "pencil.circle"
            case .checksRunning: "clock.fill"
            case .reviewRequired: "eye"
            case .approved: "checkmark.seal.fill"
            case .checksPassing: "checkmark.circle.fill"
            case .open: "arrow.triangle.pull"
            case .unavailable: "exclamationmark.triangle"
            }
        }

        var tone: HootTone {
            switch self {
            case .merged: .accent
            case .closed, .draft, .unavailable: .neutral
            case .checksFailing: .danger
            case .changesRequested: .warning
            case .approved, .checksPassing: .success
            case .checksRunning, .reviewRequired, .open: .info
            }
        }
    }

    var headline: Headline {
        guard case let .request(_, _, state, checks, review) = content else { return .unavailable }
        switch (state, checks, review) {
        case (.merged, _, _): return .merged
        case (.closed, _, _): return .closed
        case (_, .failing, _): return .checksFailing
        case (_, _, .changesRequested?): return .changesRequested
        case (.draft, _, _): return .draft
        case (_, .running, _): return .checksRunning
        case (_, _, .reviewRequired?): return .reviewRequired
        case (_, _, .approved?): return .approved
        case (_, .passing, _): return .checksPassing
        default: return .open
        }
    }

    public var summary: String {
        headline.summary
    }

    public var systemImage: String {
        headline.systemImage
    }

    public var tone: HootTone {
        headline.tone
    }

    /// "#128 · Checks failing".
    public var text: String {
        if case let .request(number, _, _, _, _) = content {
            return "\(number) · \(summary)"
        }
        return summary
    }

    /// "#128", or the summary when there's no number.
    public var shortText: String {
        if case let .request(number, _, _, _, _) = content {
            return number
        }
        return "Unavailable"
    }

    /// Open or draft checks that failed: the only state the collapsed row marks, so the list stays calm.
    public var checksFailing: Bool {
        if case let .request(_, _, state, .failing, _) = content {
            return state == .open || state == .draft
        }
        return false
    }

    /// "Pull request 128, Fix login, checks failing, changes requested".
    public var accessibilityLabel: String {
        switch content {
        case let .unavailable(reason):
            return "\(noun.capitalizedFirst) status unavailable. \(reason)"
        case let .request(number, title, state, checks, review):
            var parts = ["\(noun.capitalizedFirst) \(number.dropFirst())", title]
            switch state {
            case .open: break
            case .draft: parts.append("draft")
            case .merged: parts.append("merged")
            case .closed: parts.append("closed")
            }
            switch checks {
            case .passing: parts.append("checks passing")
            case .failing: parts.append("checks failing")
            case .running: parts.append("checks running")
            case .none: break
            }
            switch review {
            case .approved?: parts.append("approved")
            case .changesRequested?: parts.append("changes requested")
            case .reviewRequired?: parts.append("review required")
            case nil: break
            }
            return parts.joined(separator: ", ")
        }
    }

    /// The tooltip: the title, then every state in words.
    public var help: String {
        switch content {
        case let .unavailable(reason):
            return reason
        case let .request(number, title, _, _, _):
            let details = accessibilityLabel.components(separatedBy: ", ").dropFirst(2)
            return "\(number) \(title)" + (details.isEmpty ? "" : "\n" + details.joined(separator: ", ").capitalizedFirst)
        }
    }

    /// For the row's spoken summary when collapsed: "checks failing on pull request 128".
    public var rowNote: String? {
        guard checksFailing, case let .request(number, _, _, _, _) = content else { return nil }
        return "checks failing on \(noun) \(number.dropFirst())"
    }
}

extension String {
    var capitalizedFirst: String {
        prefix(1).uppercased() + dropFirst()
    }
}

/// The pull request of the expanded repository's branch: "#128 · Checks failing", with a symbol for
/// the state. Clicking it opens the pull request (or, when unavailable, whatever `action` does:
/// Settings → Accounts).
public struct PullRequestBadge: View {
    let model: PullRequestBadgeModel
    let action: () -> Void

    @Environment(\.hootForcedInteraction) private var forced
    @State private var isHovered = false

    public init(_ model: PullRequestBadgeModel, action: @escaping () -> Void = {}) {
        self.model = model
        self.action = action
    }

    public var body: some View {
        let tone = model.tone
        Button(action: action) {
            // Where the branch name leaves too little room, the state without the number (it's in
            // the tooltip and the spoken label), then the number alone.
            ViewThatFits(in: .horizontal) {
                label(model.text)
                label(model.summary)
                label(model.shortText)
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(tone.color)
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background(tone.fill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(tone.color.opacity(isHovered || forced == .hover ? 0.45 : 0), lineWidth: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: false, vertical: true)
        .trackingHover($isHovered)
        .help(model.help)
        .accessibilityLabel(model.accessibilityLabel)
        .accessibilityHint(hint)
        .accessibilityIdentifier("pull-request-badge")
    }

    private func label(_ text: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: model.systemImage)
                .font(.system(size: 9.5, weight: .bold))
                .accessibilityHidden(true)
            Text(text)
                .monospacedDigit()
                .lineLimit(1)
        }
        .fixedSize()
    }

    private var hint: String {
        if case .unavailable = model.content {
            return "Opens Settings"
        }
        return "Opens the \(model.noun) in your browser"
    }
}

/// The collapsed row's only pull request mark: a small failing-checks symbol beside the name.
public struct PullRequestChecksGlyph: View {
    let model: PullRequestBadgeModel

    public init(_ model: PullRequestBadgeModel) {
        self.model = model
    }

    public var body: some View {
        Image(systemName: "xmark.circle.fill")
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(HootColor.danger)
            .fixedSize()
            .help(model.help)
            .accessibilityHidden(true) // the row's label says it
            .accessibilityIdentifier("pull-request-checks-failing")
    }
}
