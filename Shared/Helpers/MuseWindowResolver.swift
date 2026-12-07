import Foundation

/// Turns a `muse usage --json` payload into ordered, formatted window
/// snapshots, through the same `RateWindowSnapshot.make` Codex uses, so a Muse
/// window paces, counts down and colours exactly like a Codex one.
///
/// Pure and shared by the store and the widget.
enum MuseWindowResolver {

    // MARK: - Type Methods

    static func windows(
        in usage: MuseUsageResponse,
        margin: Double = 10,
        schedule: PacingSchedule = .rolling,
        now: Date = Date()
    ) -> [RateWindowSnapshot] {
        guard let allowance = usage.allowance else { return [] }
        var result: [RateWindowSnapshot] = []

        if let window = allowance.window {
            // Classified by its declared length like Codex windows, so a
            // backend change of the 5-hour block never mislabels it.
            let kind = RateWindowKind.classify(seconds: window.windowDurationMins * 60)
            result.append(RateWindowSnapshot.make(
                kind: kind,
                usedPercent: window.usedPercent,
                resetDate: window.resetDate,
                windowDuration: window.windowDuration,
                isIdle: isIdle(usedPercent: window.usedPercent, resetDate: window.resetDate,
                               duration: window.windowDuration, now: now),
                margin: margin,
                schedule: schedule,
                now: now
            ))
        }

        if let weekly = allowance.weekly {
            result.append(RateWindowSnapshot.make(
                kind: .weekly,
                usedPercent: weekly.usedPercent,
                resetDate: weekly.resetDate,
                windowDuration: MuseUsageWeekly.duration,
                isIdle: isIdle(usedPercent: weekly.usedPercent, resetDate: weekly.resetDate,
                               duration: MuseUsageWeekly.duration, now: now),
                margin: margin,
                schedule: schedule,
                now: now
            ))
        }

        return result.sorted { lhs, rhs in
            if lhs.kind.displayOrder != rhs.kind.displayOrder {
                return lhs.kind.displayOrder < rhs.kind.displayOrder
            }
            return lhs.windowDuration < rhs.windowDuration
        }
    }

    /// A window that has not started yet: nothing used and the whole window
    /// still ahead. Its deadline is a moving target, so reset reminders skip it.
    static func isIdle(usedPercent: Double, resetDate: Date?, duration: TimeInterval, now: Date) -> Bool {
        guard usedPercent == 0, duration > 0, let resetDate else { return false }
        return resetDate.timeIntervalSince(now) >= duration - 60
    }
}
