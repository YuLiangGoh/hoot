import SwiftUI

/// Reports what just happened, next to where it happened.
///
/// Errors answer three questions: what failed (`title`), the likely reason and the next step
/// (`message`), with raw Git output behind "Technical details" (`details`). Use `compact` for
/// one-line success and info.
public struct InlineFeedback<Actions: View>: View {
    public enum Kind: Sendable {
        case success, info, warning, error

        var symbol: String {
            switch self {
            case .success: "checkmark.circle"
            case .info: "info.circle"
            case .warning, .error: "exclamationmark.triangle"
            }
        }

        var colors: (icon: Color, fill: Color) {
            switch self {
            case .success: (HootColor.success, HootColor.successFill)
            case .info: (HootColor.info, HootColor.infoFill)
            case .warning: (HootColor.warning, HootColor.warningFill)
            case .error: (HootColor.danger, HootColor.dangerFill)
            }
        }
    }

    let kind: Kind
    let title: String?
    let message: String?
    let details: String?
    let compact: Bool
    let actions: Actions

    @State private var showsDetails = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// - Parameter message: Plain text; `code` spans in backticks are set in SF Mono.
    /// - Parameter actions: At most two small buttons, the recovery first.
    public init(
        _ kind: Kind,
        title: String? = nil,
        message: String? = nil,
        details: String? = nil,
        compact: Bool = false,
        @ViewBuilder actions: () -> Actions
    ) {
        self.kind = kind
        self.title = title
        self.message = message
        self.details = details
        self.compact = compact
        self.actions = actions()
    }

    public var body: some View {
        HStack(alignment: compact ? .center : .top, spacing: HootSpace.s8) {
            Image(systemName: kind.symbol)
                .font(.system(size: 13))
                .foregroundStyle(kind.colors.icon)
                .frame(width: 16, height: 16)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                if let title {
                    Text(title).fontWeight(.semibold)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let message {
                    Text(Self.styled(message))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, title == nil ? 0 : 2)
                }
                if Actions.self != EmptyView.self {
                    HStack(spacing: HootSpace.s6) { actions }
                        .padding(.top, HootSpace.s8)
                }
                if let details {
                    detailsDisclosure(details)
                }
            }
            .font(.system(size: 12))
            .lineSpacing(2)
            .foregroundStyle(HootColor.textPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
        }
        .padding(.vertical, compact ? HootSpace.s6 : HootSpace.s10)
        .padding(.horizontal, compact ? HootSpace.s10 : HootSpace.s12)
        .background(kind.colors.fill, in: RoundedRectangle(cornerRadius: HootRadius.md))
        .accessibilityElement(children: .contain)
        .onAppear {
            // Errors are announced, like role="alert" in the design.
            if kind == .error, let title {
                AccessibilityNotification.Announcement(title).post()
            }
        }
    }

    private func detailsDisclosure(_ details: String) -> some View {
        VStack(alignment: .leading, spacing: HootSpace.s6) {
            Button {
                withAnimation(HootMotion.animation(0.14, reduceMotion: reduceMotion)) { showsDetails.toggle() }
            } label: {
                HStack(spacing: HootSpace.s4) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .semibold))
                        .rotationEffect(.degrees(showsDetails ? 90 : 0))
                    Text("Technical details")
                }
                .font(HootType.label.font)
                .foregroundStyle(HootColor.textSecondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Technical details")
            .accessibilityValue(showsDetails ? "shown" : "hidden")

            if showsDetails {
                Text(details)
                    .font(HootType.monoLog.font)
                    .lineSpacing(HootType.monoLog.lineSpacing)
                    .foregroundStyle(HootColor.textPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(HootSpace.s8)
                    .background(HootColor.surface, in: RoundedRectangle(cornerRadius: HootRadius.sm))
                    .overlay(RoundedRectangle(cornerRadius: HootRadius.sm).strokeBorder(HootColor.controlBorder, lineWidth: 0.5))
            }
        }
        .padding(.top, HootSpace.s8)
    }

    /// Sets `backticked` spans in SF Mono, as the design does for branch names and commands.
    static func styled(_ message: String) -> AttributedString {
        var result = AttributedString()
        for (index, part) in message.split(separator: "`", omittingEmptySubsequences: false).enumerated() {
            var piece = AttributedString(String(part))
            if index.isMultiple(of: 2) == false {
                piece.font = .system(size: 11.5, design: .monospaced)
            }
            result += piece
        }
        return result
    }
}

public extension InlineFeedback where Actions == EmptyView {
    init(_ kind: Kind, title: String? = nil, message: String? = nil, details: String? = nil, compact: Bool = false) {
        self.init(kind, title: title, message: message, details: details, compact: compact) { EmptyView() }
    }
}
