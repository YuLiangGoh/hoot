import HootCore
import HootDesign
import SwiftUI

/// The 30 px status line (R6): progress, a brief success message, or when Hoot last updated,
/// with the repository count on the right.
struct OverviewFooter: View {
    let model: PopoverModel

    var body: some View {
        HStack(spacing: HootSpace.s6) {
            leading
            Spacer(minLength: HootSpace.s8)
            if model.hasRepositories {
                Text(OverviewPresentation.countLabel(model.items.count, "repository", plural: "repositories"))
                    .fixedSize()
            }
        }
        .font(HootType.meta.font)
        .foregroundStyle(HootColor.textSecondary)
        .lineLimit(1)
        .padding(.horizontal, HootSpace.s14)
        .frame(height: 30)
        // One element that reads both sides, e.g. "Updated just now · Auto-fetch every 15 min, 9 repositories".
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityIdentifier("footer")
    }

    private var accessibilityText: String {
        let count = OverviewPresentation.countLabel(model.items.count, "repository", plural: "repositories")
        var leading = ""
        if model.isLoading {
            leading = "Checking \(count)…"
        } else if model.store?.isRefreshingAll == true {
            leading = "Refreshing…"
        } else if let message = model.footerMessage {
            leading = message.text
        } else if let store = model.store {
            leading = statusLine(store, now: .now)
        }
        return model.hasRepositories ? "\(leading), \(count)" : leading
    }

    @ViewBuilder private var leading: some View {
        if model.isLoading {
            HootSpinner()
            Text("Checking \(OverviewPresentation.countLabel(model.items.count, "repository", plural: "repositories"))…")
        } else if model.store?.isRefreshingAll == true {
            HootSpinner()
            Text("Refreshing…")
        } else if let message = model.footerMessage {
            if message.isSuccess {
                Image(systemName: "checkmark.circle")
                    .foregroundStyle(HootColor.success)
                    .accessibilityHidden(true)
            }
            Text(message.text)
                .foregroundStyle(HootColor.textPrimary)
                .truncationMode(.tail)
                .help(message.text)
        } else if let store = model.store {
            // Re-evaluated every 30 s so "2 min ago" stays true while the popover is open.
            TimelineView(.periodic(from: .now, by: 30)) { context in
                Text(statusLine(store, now: context.date))
            }
        }
    }

    private func statusLine(_ store: RepositoryStore, now: Date) -> String {
        let autoFetch = OverviewPresentation.autoFetchText(store.autoFetchInterval)
        let lastUpdate = store.items.compactMap(\.snapshot.lastRefreshed).max()
        guard let updated = OverviewPresentation.updatedText(lastUpdate, now: now) else { return autoFetch }
        return "Updated \(updated) · \(autoFetch)"
    }
}
