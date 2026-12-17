import SwiftUI

// The glance format of the cards that are small by default.
//
// An arranged section draws its top row large: the number at full size
// beside a ring, on the tall card, whichever card the user put there, so the
// top row of every section reads alike. These are a small card and a pacing
// card in that format. Both wear the face the glance cards wear
// (`ProviderHeroFace`) and the same chrome, so nothing tells them from one.

/// The tall card's chrome, as the glance cards draw it.
private struct GlanceCardChrome: ViewModifier {
    let accent: Color
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .padding(DS.Spacing.lg)
            .frame(height: 200)
            .frame(maxWidth: .infinity)
            .background(
                ZStack {
                    // No material, like the glance cards: see `WindowHeroCard`.
                    RoundedRectangle(cornerRadius: DS.Radius.cardLg)
                        .fill(DS.Palette.bgElevated.opacity(0.85))
                    RoundedRectangle(cornerRadius: DS.Radius.cardLg)
                        .fill(
                            LinearGradient(
                                colors: [accent.opacity(hovering ? 0.10 : 0.05), .clear],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.cardLg)
                    .stroke(accent.opacity(hovering ? 0.40 : 0.18), lineWidth: 1)
            )
            .dsShadow(hovering ? DS.Shadow.lift : DS.Shadow.subtle)
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.1), value: hovering)
    }
}

/// A small card's window in the glance format.
struct GlanceTileCard: View {
    let tile: TileDescriptor
    let provider: MetricProvider
    /// The window's pace, for the ring's glyph; nil for a window with none.
    var zone: PacingZone? = nil
    /// See `ProviderHeroFace.name`.
    var name: String? = nil

    @EnvironmentObject private var themeStore: ThemeStore
    @EnvironmentObject private var settingsStore: SettingsStore

    var body: some View {
        // Frozen or missing numbers carry no risk colour and no pace.
        let muted = tile.lastNumbersDate != nil || !tile.hasNumbers
        let mode = GaugeColorResolver.mode(
            smartColorEnabled: settingsStore.smartColorEnabled, windowDuration: tile.windowDuration
        )
        let accent = muted ? DS.Palette.textSecondary : GaugeColorResolver.color(
            mode: mode,
            utilization: tile.pct,
            resetDate: tile.resetDate,
            windowDuration: tile.windowDuration,
            theme: themeStore.current,
            thresholds: themeStore.thresholds,
            pacingMargin: Double(settingsStore.pacingMargin),
            profile: settingsStore.smartColorProfile
        )
        let gradient = muted
            ? LinearGradient(colors: [DS.Palette.textSecondary, DS.Palette.textTertiary],
                             startPoint: .topLeading, endPoint: .bottomTrailing)
            : GaugeColorResolver.gradient(
                mode: mode,
                utilization: tile.pct,
                resetDate: tile.resetDate,
                windowDuration: tile.windowDuration,
                theme: themeStore.current,
                thresholds: themeStore.thresholds,
                pacingMargin: Double(settingsStore.pacingMargin),
                profile: settingsStore.smartColorProfile,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        ProviderHeroFace(
            provider: provider,
            windowLabel: tile.label,
            pct: tile.pct,
            gaugeColor: accent,
            gaugeGradient: gradient,
            zone: muted ? nil : zone,
            resetText: tile.resetText ?? "",
            resetDate: tile.resetDate,
            name: name,
            lastNumbersDate: tile.lastNumbersDate,
            hasNumbers: tile.hasNumbers,
            // A window of days names its reset's day, as the weekly glance
            // card does.
            namesResetDay: tile.windowDuration > 86_400,
            limitReached: tile.limitReached
        )
        .modifier(GlanceCardChrome(accent: accent))
        .accessibilityElement(children: .combine)
        .help(DashboardTooltips.usage(
            window: tile.label, pct: tile.pct, countdown: tile.resetText, resetDate: tile.resetDate,
            windowDuration: tile.windowDuration, hasNumbers: tile.hasNumbers,
            lastNumbersDate: tile.lastNumbersDate
        ))
    }
}

/// A pacing card in the glance format: the signed delta where the
/// percentage would be, the ring at the window's usage with the pace's
/// glyph, and the pace's message where the reset line would be.
struct GlancePacingCard: View {
    let provider: MetricProvider
    let pacing: PacingResult
    /// "Session pacing", "Weekly pacing".
    let label: String
    /// Said in place of the pace's own message (the time left to cool down).
    var caption: String? = nil
    /// See `ProviderHeroFace.name`.
    var name: String? = nil

    @EnvironmentObject private var themeStore: ThemeStore

    var body: some View {
        let tint = themeStore.current.pacingColor(for: pacing.zone)
        ProviderHeroFace(
            provider: provider,
            windowLabel: label,
            pct: Int(min(max(pacing.actualUsage, 0), 100)),
            gaugeColor: tint,
            gaugeGradient: themeStore.current.pacingGradient(for: pacing.zone),
            zone: pacing.zone,
            resetText: "",
            resetDate: nil,
            name: name,
            numberText: "\(pacing.delta >= 0 ? "+" : "")\(Int(pacing.delta))",
            caption: caption ?? pacing.message
        )
        .modifier(GlanceCardChrome(accent: tint))
        .accessibilityElement(children: .combine)
        .help(DashboardTooltips.pacingCard(label: label, pacing: pacing))
    }
}
