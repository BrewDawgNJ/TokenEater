import SwiftUI

/// What the dashboard's cards say on hover.
///
/// A card shows a number, a ring and a countdown; the tooltip says in words
/// what they are (which window, how much of its limit is used, when it
/// resets, how the pace compares with an even burn) and what a click or a
/// right-click does, since neither is written on the card.
enum DashboardTooltips {
    /// The non-nil parts, one per line.
    static func lines(_ parts: String?...) -> String {
        parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// "Weekly usage: 76% of the limit used. Resets in 2d 6h (Mon 6:00 AM)"
    static func usage(
        window: String,
        pct: Int,
        countdown: String?,
        resetDate: Date?,
        windowDuration: TimeInterval,
        hasNumbers: Bool = true,
        lastNumbersDate: Date? = nil
    ) -> String {
        guard hasNumbers else {
            return String(format: String(localized: "tooltip.dashboard.usage.none"), window)
        }
        if let lastNumbersDate {
            return String(format: String(localized: "tooltip.dashboard.usage.stale"),
                          window, pct, lastNumbersDate.formatted(.relative(presentation: .named)))
        }
        guard let countdown, !countdown.isEmpty else {
            return String(format: String(localized: "tooltip.dashboard.usage"), window, pct)
        }
        guard let resetDate, resetDate > Date() else {
            return String(format: String(localized: "tooltip.dashboard.usage.resets"), window, pct, countdown)
        }
        return String(format: String(localized: "tooltip.dashboard.usage.resets.at"),
                      window, pct, countdown, clock(resetDate, windowDuration: windowDuration))
    }

    /// "Pace: Hot, 33% ahead of an even burn", nil with no pace.
    static func pace(_ pacing: PacingResult?) -> String? {
        guard let pacing else { return nil }
        let zone = zoneName(pacing.zone)
        let delta = Int(pacing.delta)
        if delta > 0 {
            return String(format: String(localized: "tooltip.dashboard.pace.ahead"), zone, delta)
        }
        if delta < 0 {
            return String(format: String(localized: "tooltip.dashboard.pace.under"), zone, -delta)
        }
        return String(format: String(localized: "tooltip.dashboard.pace.even"), zone)
    }

    /// What a pacing card's numbers are measured against.
    static func pacingCard(label: String, pacing: PacingResult) -> String {
        let used = Int(pacing.actualUsage.rounded())
        let expected = Int(pacing.expectedUsage.rounded())
        let delta = Int(pacing.delta)
        let key: String.LocalizationValue = delta > 0 ? "tooltip.dashboard.pacing.ahead"
            : delta < 0 ? "tooltip.dashboard.pacing.under" : "tooltip.dashboard.pacing.even"
        return lines(
            String(format: String(localized: key), label, used, expected, abs(delta)),
            String(localized: "tooltip.dashboard.pacing.marker")
        )
    }

    static func zoneName(_ zone: PacingZone) -> String {
        switch zone {
        case .chill:   String(localized: "pacing.zone.chill")
        case .onTrack: String(localized: "pacing.zone.ontrack")
        case .warning: String(localized: "pacing.zone.warning")
        case .hot:     String(localized: "pacing.zone.hot")
        }
    }

    /// "1:00 AM" for a window of hours, "Mon 6:00 AM" for one of days.
    private static func clock(_ date: Date, windowDuration: TimeInterval) -> String {
        windowDuration <= 86_400
            ? date.formatted(.dateTime.hour().minute())
            : date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }
}
