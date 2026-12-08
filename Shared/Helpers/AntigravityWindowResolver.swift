import Foundation

/// Turns an `agy usage --json` payload into ordered, formatted window
/// snapshots through `RateWindowSnapshot.make`, so an Antigravity window paces,
/// counts down and colours exactly like a Codex or Muse one.
///
/// Every bucket becomes a window, classified by the length its `window` name
/// declares ("5h", "weekly"), never by its position. Each model group has its
/// own limits ("Gemini Models", "Claude and GPT models"), so the same kind of
/// window can come once per group: the one closest to its limit is drawn, as
/// the one that stops you first, and on a tie the one with a reset time (an
/// unused group's limits carry none), then the one agy lists first.
///
/// Pure and shared by the store and the widget.
enum AntigravityWindowResolver {

    static func windows(
        in usage: AntigravityUsageResponse,
        margin: Double = 10,
        schedule: PacingSchedule = .rolling,
        now: Date = Date()
    ) -> [RateWindowSnapshot] {
        var result: [RateWindowSnapshot] = []

        for bucket in usage.groups.flatMap(\.buckets) {
            let duration = bucket.windowDuration ?? 0
            let kind = RateWindowKind.classify(seconds: Int(duration))
            let snapshot = RateWindowSnapshot.make(
                kind: kind,
                usedPercent: bucket.usedPercent,
                resetDate: bucket.resetDate,
                windowDuration: duration,
                isIdle: MuseWindowResolver.isIdle(usedPercent: bucket.usedPercent, resetDate: bucket.resetDate,
                                                  duration: duration, now: now),
                margin: margin,
                schedule: schedule,
                now: now
            )
            if let index = result.firstIndex(where: { $0.id == snapshot.id }) {
                if Self.drawsBefore(snapshot, result[index]) { result[index] = snapshot }
            } else {
                result.append(snapshot)
            }
        }

        return result.sorted { lhs, rhs in
            if lhs.kind.displayOrder != rhs.kind.displayOrder {
                return lhs.kind.displayOrder < rhs.kind.displayOrder
            }
            return lhs.windowDuration < rhs.windowDuration
        }
    }

    /// Whether `candidate` replaces `current` for the same kind of window.
    static func drawsBefore(_ candidate: RateWindowSnapshot, _ current: RateWindowSnapshot) -> Bool {
        if candidate.utilization != current.utilization { return candidate.utilization > current.utilization }
        return candidate.resetDate != nil && current.resetDate == nil
    }
}
