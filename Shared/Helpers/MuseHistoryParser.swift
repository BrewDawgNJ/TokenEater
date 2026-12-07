import Foundation

/// Turns one Muse session log (`~/.local/share/muse/sessions/YYYY/MM/DD/<id>/session.jsonl`,
/// and each sub-agent's own `subagent/<id>/session.jsonl`) into hourly buckets.
///
/// Every model call is one `model_completed` event carrying the model id and
/// the provider's raw counters. A sub-agent's calls live only in its own file
/// (never mirrored into the parent's), so every file is summed and none is
/// deduplicated. Only a top-level file counts as a session: a sub-agent is
/// work inside a session the user started, not another one.
enum MuseHistoryParser {

    /// The one event that carries token usage. Lines without it are skipped
    /// before any JSON is decoded.
    static let usageMarker = "\"model_completed\""

    private static let projectPattern = try? NSRegularExpression(
        pattern: #""(?:workspace_root|cwd)":"((?:[^"\\]|\\.)*)""#
    )

    static func parse(_ content: String, path: String, mtime: Date) throws -> HistoryFileCacheEntry {
        let isSubagent = path.contains("/subagent/")
        let project = projectPath(in: content) ?? "Muse"
        var buckets: [Date: HistoryBucket] = [:]
        var sawUsage = false

        var cancelled = false
        content.enumerateLines { line, stop in
            if Task.isCancelled { cancelled = true; stop = true; return }
            guard line.contains(usageMarker),
                  let data = line.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let payload = object["payload"] as? [String: Any],
                  let event = payload["event"] as? [String: Any],
                  event["kind"] as? String == "model_completed",
                  let usage = event["usage"] as? [String: Any],
                  let recordedAt = (object["recorded_at"] as? NSNumber)?.doubleValue
            else { return }

            let counts = Counts(usage)
            guard counts.isValid, counts.active + counts.cacheRead > 0 else { return }
            // `recorded_at` is epoch microseconds.
            let date = Date(timeIntervalSince1970: recordedAt / 1_000_000)
            let hour = Calendar.current.dateInterval(of: .hour, for: date)?.start ?? date
            let model = (event["model"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "muse"

            var bucket = buckets[hour] ?? HistoryBucket.merging(.empty, .empty, date: hour)
            bucket.tokensByModel[.muse(model: model), default: 0] += counts.active
            bucket.tokensByProject[project, default: 0] += counts.active
            bucket.inputTokens += counts.uncachedInput
            bucket.outputTokens += counts.output
            bucket.cacheReadTokens += counts.cacheRead
            bucket.cacheCreateTokens += counts.cacheWrite
            buckets[hour] = bucket
            sawUsage = true
        }
        if cancelled { throw CancellationError() }

        let sessionID = isSubagent ? nil : sessionID(from: path)
        if sawUsage, sessionID != nil, let earliest = buckets.keys.min() {
            buckets[earliest]?.sessionsCount = 1
        }
        return HistoryFileCacheEntry(
            path: path, mtime: mtime,
            buckets: buckets.values.sorted { $0.date < $1.date },
            sessionIds: sessionID.map { [$0] } ?? []
        )
    }

    /// The session folder's name, the id Muse gives the session.
    static func sessionID(from path: String) -> String? {
        let parts = path.split(separator: "/")
        guard parts.count >= 2, parts.last == "session.jsonl" else { return nil }
        return String(parts[parts.count - 2])
    }

    /// The first workspace the log names, as the project the tokens belong to.
    static func projectPath(in content: String) -> String? {
        guard let pattern = projectPattern else { return nil }
        let range = NSRange(content.startIndex..., in: content)
        guard let match = pattern.firstMatch(in: content, range: range),
              let captured = Range(match.range(at: 1), in: content) else { return nil }
        let raw = String(content[captured])
        // Unescape through JSON so `\/` and `\"` read as written.
        if let data = "\"\(raw)\"".data(using: .utf8),
           let decoded = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) as? String,
           !decoded.isEmpty {
            return decoded
        }
        return raw.isEmpty ? nil : raw
    }

    /// One call's counters, normalised to the History vocabulary.
    ///
    /// Muse records the provider's raw numbers, and whether cached tokens sit
    /// inside or beside `input_tokens` depends on the provider (Muse's own
    /// schema says so). Inside is the OpenAI convention Codex logs follow, so
    /// it is the reading here; when the cache counts could not fit inside the
    /// input they are taken as beside it instead, rather than going negative.
    struct Counts {
        let uncachedInput: Int
        let cacheRead: Int
        let cacheWrite: Int
        let output: Int

        init(_ usage: [String: Any]) {
            func int(_ key: String) -> Int { max(0, (usage[key] as? NSNumber)?.intValue ?? 0) }
            let input = int("input_tokens")
            let read = max(int("cache_read_tokens"), int("cached_tokens"))
            let write = int("cache_write_tokens")
            cacheRead = read
            cacheWrite = write
            output = int("output_tokens")
            uncachedInput = read + write <= input ? input - read - write : input
        }

        /// Uncached input, cache writes and output: the same "active" sum
        /// Claude and Codex chart.
        var active: Int { uncachedInput + cacheWrite + output }

        var isValid: Bool { uncachedInput >= 0 && output >= 0 }
    }
}
