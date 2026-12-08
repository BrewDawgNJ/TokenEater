import WidgetKit
import Foundation

struct AntigravityEntry: TimelineEntry {
    let date: Date
    let usage: AntigravityUsageResponse?
    let isEnabled: Bool
    let isStale: Bool
    let lastSync: Date?
    let error: String?
    var pacingMargin: Double = 10
    /// The name the user gave the provider in Settings, nil for its own.
    var displayName: String? = nil

    static var placeholder: AntigravityEntry {
        let now = Date()
        let reset = ISO8601DateFormatter().string(from: now.addingTimeInterval(259_200))
        return AntigravityEntry(
            date: now,
            usage: AntigravityUsageResponse(groups: [AntigravityQuotaGroup(name: "Gemini Models", buckets: [
                AntigravityQuotaBucket(id: "gemini-weekly", window: "weekly", remainingFraction: 0.48, resetTime: reset),
            ])]),
            isEnabled: true, isStale: false, lastSync: now, error: nil
        )
    }
}
