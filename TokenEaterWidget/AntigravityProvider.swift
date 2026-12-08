import WidgetKit
import Foundation

/// Reads `antigravity.json`, which the app writes after each `antigravity usage` answer.
/// Like the Codex widget, it never runs the CLI and never reads a login.
struct AntigravityProvider: TimelineProvider {
    private let sharedFile = AntigravitySharedFileService()

    func placeholder(in context: Context) -> AntigravityEntry { .placeholder }

    func getSnapshot(in context: Context, completion: @escaping (AntigravityEntry) -> Void) {
        completion(context.isPreview ? .placeholder : fetchEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<AntigravityEntry>) -> Void) {
        let entry = fetchEntry()
        completion(Timeline(entries: [entry], policy: .after(entry.date.addingTimeInterval(300))))
    }

    private func fetchEntry() -> AntigravityEntry {
        sharedFile.invalidateCache()
        WidgetTheme.invalidate()
        let now = Date()
        let exists = FileManager.default.fileExists(atPath: sharedFile.fileURL.path)
        let cached = sharedFile.cachedUsage
        let lastSync = sharedFile.lastSyncDate
        return AntigravityEntry(
            date: now, usage: cached?.usage,
            isEnabled: !exists || sharedFile.isEnabled,
            isStale: lastSync.map { now.timeIntervalSince($0) > 900 } ?? true,
            lastSync: lastSync,
            error: cached == nil ? String(localized: "error.nodata") : nil,
            pacingMargin: sharedFile.pacingMargin,
            displayName: sharedFile.displayName
        )
    }
}
