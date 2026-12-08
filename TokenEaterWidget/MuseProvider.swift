import WidgetKit
import Foundation

/// Reads `muse.json`, which the app writes after each `muse usage` answer.
/// Like the Codex widget, it never runs the CLI and never reads a login.
struct MuseProvider: TimelineProvider {
    private let sharedFile = MuseSharedFileService()

    func placeholder(in context: Context) -> MuseEntry { .placeholder }

    func getSnapshot(in context: Context, completion: @escaping (MuseEntry) -> Void) {
        completion(context.isPreview ? .placeholder : fetchEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MuseEntry>) -> Void) {
        let entry = fetchEntry()
        completion(Timeline(entries: [entry], policy: .after(entry.date.addingTimeInterval(300))))
    }

    private func fetchEntry() -> MuseEntry {
        sharedFile.invalidateCache()
        WidgetTheme.invalidate()
        let now = Date()
        let exists = FileManager.default.fileExists(atPath: sharedFile.fileURL.path)
        let cached = sharedFile.cachedUsage
        let lastSync = sharedFile.lastSyncDate
        return MuseEntry(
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
