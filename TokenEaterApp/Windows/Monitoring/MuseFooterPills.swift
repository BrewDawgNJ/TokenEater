import SwiftUI

/// The pills under Muse's section: its plan tier. Muse reports no credits or
/// reset vouchers, so unlike `CodexFooterPills` there is nothing else to say,
/// and a section with no tier known yet draws no row at all.
struct MuseFooterPills: View {
    @EnvironmentObject private var museStore: MuseUsageStore

    var body: some View {
        DashboardPillRow(pills: pills)
    }

    private var pills: [DashboardPill] { Self.pills(of: museStore) }

    static func pills(of museStore: MuseUsageStore) -> [DashboardPill] {
        guard let plan = museStore.planLabel else { return [] }
        return [DashboardPill(
            id: "tier", icon: "sparkles", label: String(localized: "dashboard.tier"),
            value: plan, tint: DS.Palette.textTertiary,
            help: String(format: String(localized: "tooltip.dashboard.pill.tier"), plan)
        )]
    }
}
