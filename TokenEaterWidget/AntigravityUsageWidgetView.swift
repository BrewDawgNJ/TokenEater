import SwiftUI
import WidgetKit

/// The Antigravity widget: Codex's layout over Antigravity's two windows. Plan tier in
/// the header instead of reset vouchers, which Antigravity does not have.

struct AntigravityUsageWidgetView: View {
    let entry: AntigravityEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if !entry.isEnabled {
                ErrorContent(message: String(localized: "widget.antigravity.disabled"))
            } else if let usage = entry.usage {
                let windows = AntigravityWindowResolver.windows(in: usage, margin: entry.pacingMargin, schedule: WidgetTheme.pacingSchedule, now: entry.date)
                if windows.isEmpty {
                    ErrorContent(message: String(localized: "antigravity.status.noUsage"))
                } else {
                    content(usage: usage, windows: windows)
                }
            } else {
                ErrorContent(message: entry.error ?? String(localized: "error.nodata"))
            }
        }
        .widgetURL(URL(string: "tokeneater://open?section=monitoring"))
        .modifier(WidgetBackgroundModifier())
    }

    private func content(usage: AntigravityUsageResponse, windows: [RateWindowSnapshot]) -> some View {
        VStack(spacing: 5) {
            WidgetHeader(LocalizedStringKey(entry.displayName ?? MetricProvider.antigravity.toolName)) {
                // agy names no plan; the first model group says what the
                // limit covers ("Gemini Models").
                if let group = usage.groups.first?.name {
                    Text(group)
                        .font(.system(size: family == .systemSmall ? 7.5 : 9, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color(hex: WidgetTheme.theme.widgetText).opacity(0.55))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            // Top-aligned: the rings line up whatever the text under each.
            HStack(alignment: .top, spacing: 8) {
                ForEach(family == .systemSmall ? Array(windows.prefix(1)) : windows) { window in
                    ring(window)
                }
                if family == .systemMedium, let weekly = windows.first(where: { $0.kind == .weekly }), let pacing = weekly.pacing {
                    CircularPacingView(pacing: pacing)
                }
            }
            if windows.contains(where: { $0.utilization >= 100 }) {
                Text("codex.limitReached")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.red)
            }
            Spacer(minLength: 0)
            HStack {
                if let lastSync = entry.lastSync {
                    Text(String(format: String(localized: "widget.updated"), lastSync.relativeFormatted))
                        .font(.system(size: 8, design: .rounded))
                        .foregroundStyle(Color(hex: WidgetTheme.theme.widgetText).opacity(0.4))
                }
                Spacer(minLength: 0)

                if entry.isStale {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 9))
                        .foregroundStyle(.orange)
                        .accessibilityLabel(String(localized: "widget.codex.stale"))
                }
            }
        }
    }

    private func ring(_ window: RateWindowSnapshot) -> some View {
        // Each ring shows its own number; only a window at or over its cap
        // turns red, as on the Codex widget.
        let pct = window.pct
        let gradient = pct >= 100
            ? LinearGradient(colors: [.red], startPoint: .top, endPoint: .bottom)
            : GaugeColorResolver.gradient(
                mode: GaugeColorResolver.mode(smartColorEnabled: WidgetTheme.smartColorEnabled, windowDuration: window.windowDuration),
                utilization: pct, resetDate: window.resetDate, windowDuration: window.windowDuration,
                theme: WidgetTheme.theme, thresholds: WidgetTheme.thresholds,
                pacingMargin: entry.pacingMargin, now: entry.date,
                profile: WidgetTheme.smartColorProfile, startPoint: .topLeading, endPoint: .bottomTrailing
            )
        return VStack(spacing: 4) {
            ZStack {
                Circle().stroke(.white.opacity(0.08), lineWidth: 5)
                Circle()
                    .trim(from: 0, to: CGFloat(min(max(pct, 0), 100)) / 100)
                    .stroke(gradient, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(pct)%")
                    .font(.system(size: family == .systemSmall ? 20 : 13, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color(hex: WidgetTheme.theme.widgetText))
            }
            .frame(width: family == .systemSmall ? 64 : 50, height: family == .systemSmall ? 64 : 50)
            Text(window.label)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Color(hex: WidgetTheme.theme.widgetText).opacity(0.85))
            // Bold and a step up, like the Claude usage widget's (#295).
            Text(window.relativeReset)
                .font(DS.Typography.countdown(10))
                .foregroundStyle(Color(hex: WidgetTheme.theme.widgetText).opacity(0.45))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Antigravity \(window.label)")
        .accessibilityValue("\(pct)%, \(window.relativeReset)")
    }
}
