import Foundation

/// Turns a raw usage payload into ordered, formatted window snapshots.
///
/// Pure and shared by the store, the widget and the connection test so no
/// surface re-derives window classification, countdown strings or pacing on its
/// own (and none of them can disagree about which window is the session one).
enum CodexWindowResolver {

    // MARK: - Type Methods

    static func windows(
        in usage: CodexUsageResponse,
        margin: Double = 10,
        schedule: PacingSchedule = .rolling,
        now: Date = Date()
    ) -> [RateWindowSnapshot] {
        guard let rateLimit = usage.rateLimit else { return [] }
        return rateLimit.windows
            .map { snapshot(for: $0, margin: margin, schedule: schedule, now: now) }
            .sorted { lhs, rhs in
                if lhs.kind.displayOrder != rhs.kind.displayOrder {
                    return lhs.kind.displayOrder < rhs.kind.displayOrder
                }
                return lhs.windowDuration < rhs.windowDuration
            }
    }

    static func snapshot(
        for window: CodexRateWindow,
        margin: Double = 10,
        schedule: PacingSchedule = .rolling,
        now: Date = Date()
    ) -> RateWindowSnapshot {
        RateWindowSnapshot.make(
            kind: window.kind,
            usedPercent: window.usedPercent,
            resetDate: window.resetDate,
            windowDuration: window.windowDuration,
            isIdle: window.isIdle,
            margin: margin,
            schedule: schedule,
            now: now
        )
    }
}
