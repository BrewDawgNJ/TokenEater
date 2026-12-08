import Foundation

/// Turns an `agy usage --json` payload into ordered, formatted window
/// snapshots through `RateWindowSnapshot.make`, so an Antigravity window paces,
/// counts down and colours exactly like a Codex or Muse one.
///
/// Every bucket of every group becomes a window, classified by the length its
/// `window` name declares ("weekly"), never by its position. Two buckets of the
/// same kind and length (two model groups, each with its own week) would draw
/// as one: the first is kept, as the one agy lists first.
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
        var seen = Set<String>()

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
            guard seen.insert(snapshot.id).inserted else { continue }
            result.append(snapshot)
        }

        return result.sorted { lhs, rhs in
            if lhs.kind.displayOrder != rhs.kind.displayOrder {
                return lhs.kind.displayOrder < rhs.kind.displayOrder
            }
            return lhs.windowDuration < rhs.windowDuration
        }
    }
}
