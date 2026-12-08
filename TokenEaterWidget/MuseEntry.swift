import WidgetKit
import Foundation

struct MuseEntry: TimelineEntry {
    let date: Date
    let usage: MuseUsageResponse?
    let isEnabled: Bool
    let isStale: Bool
    let lastSync: Date?
    let error: String?
    var pacingMargin: Double = 10
    /// The name the user gave the provider in Settings, nil for its own.
    var displayName: String? = nil

    static var placeholder: MuseEntry {
        let now = Date()
        let ms = Int64(now.timeIntervalSince1970 * 1000)
        return MuseEntry(
            date: now,
            usage: MuseUsageResponse(allowance: MuseAllowance(
                observedAtMs: ms,
                tier: "muse_pro",
                window: MuseUsageWindow(usedPercent: 35, resetsAtMs: ms + 3_600_000, windowDurationMins: 300),
                weekly: MuseUsageWeekly(usedPercent: 52, resetsAtMs: ms + 259_200_000)
            )),
            isEnabled: true, isStale: false, lastSync: now, error: nil
        )
    }
}
