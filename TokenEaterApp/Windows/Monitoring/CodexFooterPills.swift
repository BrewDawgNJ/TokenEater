import SwiftUI

/// Codex's plan, reset credits and balance, as one row of pills.
///
/// The dashboard's `footer` block draws this for Codex the way `footerPills`
/// draws Claude's. A block that only one provider could draw would not be a
/// block.
struct CodexFooterPills: View {
    @EnvironmentObject private var codexStore: CodexUsageStore

    var body: some View {
        DashboardPillRow(pills: pills)
    }

    private var pills: [DashboardPill] { Self.pills(of: codexStore) }

    /// ChatGPT's usage settings on the web, where a banked reset is used: the
    /// overview there shows the same "1 reset available" and takes the
    /// click. TokenEater only links to it, and never spends one.
    static let usagePageURL = URL(string: "https://chatgpt.com/settings/usage?tab=overview")!

    /// The pills Codex has to show, in order; empty when it has none.
    static func pills(of codexStore: CodexUsageStore) -> [DashboardPill] {
        var pills: [DashboardPill] = []
        if codexStore.planType != .unknown {
            pills.append(DashboardPill(
                id: "tier", icon: "sparkles", label: String(localized: "dashboard.tier"),
                value: codexStore.planType.displayLabel, tint: codexStore.planType.badgeColor,
                help: String(format: String(localized: "tooltip.dashboard.pill.tier"),
                             codexStore.planType.displayLabel)
            ))
        }
        if let resets = codexStore.lastUsage?.resetCreditsAvailable {
            pills.append(DashboardPill(
                id: "resets",
                icon: "arrow.counterclockwise",
                value: resets == 1
                    ? String(localized: "widget.codex.reset.single")
                    : String(format: String(localized: "widget.codex.resets"), max(0, resets)),
                tint: resets > 0 ? .orange : DS.Palette.textTertiary,
                help: String(localized: "tooltip.dashboard.pill.resets"),
                url: usagePageURL
            ))
        }
        // The credit balance used to be a bare line of small text under this
        // row, which read as a caption for the pills above rather than as
        // another fact of the same kind. It is the same kind of fact, so it
        // gets the same pill.
        if let credits = codexStore.credits {
            if credits.overageLimitReached == true {
                pills.append(DashboardPill(
                    id: "credits", icon: "exclamationmark.circle",
                    value: String(localized: "codex.credits.cap"), tint: .orange,
                    help: String(localized: "tooltip.dashboard.pill.creditsCap")
                ))
            } else if credits.hasCredits == true {
                pills.append(DashboardPill(
                    id: "credits",
                    icon: "creditcard",
                    value: credits.unlimited == true
                        ? String(localized: "codex.credits.unlimited")
                        : String(format: String(localized: "codex.credits.balance"),
                                 credits.displayBalance ?? "-"),
                    tint: DS.Palette.textTertiary,
                    help: String(localized: "tooltip.dashboard.pill.credits")
                ))
            }
        }
        return pills
    }
}
