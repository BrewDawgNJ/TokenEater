import SwiftUI

/// Muse's glance card when the CLI reports no window at all: a login whose
/// server sends no allowance (`server_sent_no_usage`), or one with no limits
/// to track. With no limit known there is no percentage, and a 0% ring would
/// read as "unused", so the card shows what Muse's own logs say instead:
/// tokens in the last five hours, and over the last seven days.
///
/// Same footprint as `WindowHeroCard` (200 pt, same fill and stroke), so a
/// row of sections keeps one height whichever card a column draws.
struct MuseActivityCard: View {
    let activity: MuseLocalActivity?

    @Environment(\.dashboardColumnHeaded) private var columnHeaded
    @EnvironmentObject private var settingsStore: SettingsStore
    @State private var hovering = false

    private var tint: Color { MuseUsageStore.badgeTint }

    private var title: String {
        let label = String(localized: "dashboard.muse.lastFiveHours").uppercased()
        guard !columnHeaded else { return label }
        return settingsStore.providerIdentities.name(for: .muse).uppercased() + " · " + label
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            HStack(spacing: DS.Spacing.xs) {
                ProviderGlyph(provider: .muse, size: 11)
                    .foregroundStyle(tint)
                    .dsGlow(tint, radius: 4, opacity: 0.6)
                Text(title)
                    .font(DS.Typography.micro)
                    .tracking(1.5)
                    .foregroundStyle(DS.Palette.textSecondary)
                    .lineLimit(1)
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(activity.map { TokenFormatter.compact($0.lastFiveHours) } ?? "--")
                    .font(.system(size: 56, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .dsGlow(tint, radius: 10, opacity: 0.35)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(String(localized: "dashboard.muse.tokens"))
                    .font(.system(size: 16, weight: .heavy, design: .rounded))
                    .foregroundStyle(tint.opacity(0.6))
                    .lineLimit(1)
            }

            HStack(spacing: DS.Spacing.xs) {
                Image(systemName: "calendar")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DS.Palette.textTertiary)
                Text(String(localized: "dashboard.muse.sevenDays").uppercased())
                    .font(DS.Typography.micro)
                    .tracking(1.2)
                    .foregroundStyle(DS.Palette.textTertiary)
                Text(activity.map { TokenFormatter.compact($0.lastSevenDays) } ?? "--")
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(DS.Palette.textPrimary)
            }
            .lineLimit(1)

            Spacer(minLength: 0)

            Text(String(localized: "dashboard.muse.localSource"))
                .font(.system(size: 10))
                .foregroundStyle(DS.Palette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(2)
        }
        .padding(DS.Spacing.lg)
        .frame(height: 200)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: DS.Radius.cardLg)
                    .fill(DS.Palette.bgElevated.opacity(0.85))
                RoundedRectangle(cornerRadius: DS.Radius.cardLg)
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(hovering ? 0.10 : 0.05), .clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.cardLg)
                .stroke(tint.opacity(hovering ? 0.40 : 0.18), lineWidth: 1)
        )
        .dsShadow(hovering ? DS.Shadow.lift : DS.Shadow.subtle)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.1), value: hovering)
        .accessibilityElement(children: .combine)
        // The exact counts: the card rounds them ("1.2M").
        .help(activity.map {
            String(format: String(localized: "tooltip.dashboard.muse.activity"),
                   $0.lastFiveHours.formatted(), $0.lastSevenDays.formatted())
        } ?? String(localized: "dashboard.muse.localSource"))
    }
}
