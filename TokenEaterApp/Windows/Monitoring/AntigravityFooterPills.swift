import SwiftUI

/// The pills under Antigravity's section: its plan tier. Antigravity reports no credits or
/// reset vouchers, so unlike `CodexFooterPills` there is nothing else to say,
/// and a section with no tier known yet draws no row at all.
struct AntigravityFooterPills: View {
    @EnvironmentObject private var antigravityStore: AntigravityUsageStore

    var body: some View {
        DashboardPillRow(pills: pills)
    }

    private var pills: [DashboardPill] { Self.pills(of: antigravityStore) }

    static func pills(of antigravityStore: AntigravityUsageStore) -> [DashboardPill] {
        guard let plan = antigravityStore.planLabel else { return [] }
        return [DashboardPill(
            id: "tier", icon: "sparkles", label: String(localized: "dashboard.tier"),
            value: plan, tint: DS.Palette.textTertiary,
            help: String(format: String(localized: "tooltip.dashboard.pill.tier"), plan)
        )]
    }
}
