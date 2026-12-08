import Foundation

// MARK: - `agy usage --json`

/// The Antigravity CLI's answer to `agy usage --json` (verbatim from agy 1.5.25):
///
/// ```json
/// {"conversation_id":"","status":"SUCCESS","response":"Gemini Models\tWeekly Limit Remaining\t99%\t…",
///  "command":{"name":"usage","data":{"description":"…","groups":[
///    {"name":"Gemini Models","description":"Models within this group: …","buckets":[
///      {"id":"gemini-weekly","name":"Weekly Limit Remaining","description":"…",
///       "window":"weekly","remaining_fraction":0.9892,"reset_time":"2026-12-15T02:30:27Z"}]}]}}}
/// ```
///
/// Models are grouped, each group shares its limits, and each limit is a
/// bucket: a named window, the fraction still left and when it refills. Only
/// those numbers cross into TokenEater: no token, no account.
///
/// Decoding is tolerant (`try?` per field), like the Codex and Muse payloads:
/// a renamed or missing field drops that number, never the whole answer.
/// Encoding writes the same shape back, so the widget cache reads like a CLI
/// answer.
struct AntigravityUsageResponse: Codable, Equatable {
    /// "SUCCESS" on a good answer.
    let status: String?
    let groups: [AntigravityQuotaGroup]

    init(status: String? = "SUCCESS", groups: [AntigravityQuotaGroup]) {
        self.status = status
        self.groups = groups
    }

    /// Any bucket at all: what is worth caching and drawing.
    var hasQuota: Bool { groups.contains { !$0.buckets.isEmpty } }

    var isSuccess: Bool { status == nil || status == "SUCCESS" }

    enum CodingKeys: String, CodingKey { case status, command }
    private enum CommandKeys: String, CodingKey { case name, data }
    private enum DataKeys: String, CodingKey { case groups }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        status = try? container.decode(String.self, forKey: .status)
        let command = try? container.nestedContainer(keyedBy: CommandKeys.self, forKey: .command)
        let data = try? command?.nestedContainer(keyedBy: DataKeys.self, forKey: .data)
        groups = data?.decodeLossyArray(AntigravityQuotaGroup.self, forKey: .groups) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(status, forKey: .status)
        var command = container.nestedContainer(keyedBy: CommandKeys.self, forKey: .command)
        try command.encode("usage", forKey: .name)
        var data = command.nestedContainer(keyedBy: DataKeys.self, forKey: .data)
        try data.encode(groups, forKey: .groups)
    }
}

/// Models that share their limits ("Gemini Models").
struct AntigravityQuotaGroup: Codable, Equatable {
    let name: String?
    let buckets: [AntigravityQuotaBucket]

    init(name: String?, buckets: [AntigravityQuotaBucket]) {
        self.name = name
        self.buckets = buckets
    }

    enum CodingKeys: String, CodingKey { case name, buckets }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try? container.decode(String.self, forKey: .name)
        buckets = container.decodeLossyArray(AntigravityQuotaBucket.self, forKey: .buckets)
    }
}

/// One limit: its window, what is left of it and when it refills.
struct AntigravityQuotaBucket: Codable, Equatable {
    let id: String?
    let name: String?
    /// "weekly" in every answer seen so far.
    let window: String?
    /// 0...1 of the limit still available.
    let remainingFraction: Double?
    /// ISO 8601, as sent.
    let resetTime: String?

    init(id: String? = nil, name: String? = nil, window: String?, remainingFraction: Double?, resetTime: String?) {
        self.id = id
        self.name = name
        self.window = window
        self.remainingFraction = remainingFraction
        self.resetTime = resetTime
    }

    enum CodingKeys: String, CodingKey {
        case id, name, window
        case remainingFraction = "remaining_fraction"
        case resetTime = "reset_time"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try? container.decode(String.self, forKey: .id)
        name = try? container.decode(String.self, forKey: .name)
        window = try? container.decode(String.self, forKey: .window)
        remainingFraction = try? container.decode(Double.self, forKey: .remainingFraction)
        resetTime = try? container.decode(String.self, forKey: .resetTime)
    }

    /// Percent of the limit used, 0 when the fraction is missing. Rounded to
    /// a tenth so 0.98919999 reads as the 1.1% the CLI means.
    var usedPercent: Double {
        guard let remainingFraction else { return 0 }
        let used = (1 - min(max(remainingFraction, 0), 1)) * 100
        return (used * 10).rounded() / 10
    }

    /// Nil for the Unix epoch, which agy sends for a limit nobody has
    /// started yet ("1970-01-01T00:00:00Z").
    var resetDate: Date? {
        guard let resetTime,
              let date = Self.fractional.date(from: resetTime) ?? Self.plain.date(from: resetTime),
              date.timeIntervalSince1970 > 0 else { return nil }
        return date
    }

    /// The window's length from its name; nil for a name not seen yet, which
    /// then draws as a window of unknown length rather than a wrong one.
    var windowDuration: TimeInterval? {
        switch window?.lowercased() {
        case "weekly", "week", "7d": return 7 * 86_400
        case "daily", "day", "24h": return 86_400
        case "5h", "five_hour", "5_hour", "session": return 5 * 3_600
        case "hourly", "hour", "1h": return 3_600
        case "monthly", "month", "30d": return 30 * 86_400
        default: return nil
        }
    }

    private static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let plain: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
}

// MARK: - Connection state

/// Where the Antigravity connection stands, as the store reports it. Never
/// carries a token or an account.
enum AntigravityAuthState: Equatable {
    case notInstalled
    case unknown
    case notLoggedIn
    /// Logged in, answering; `hasQuota` false when it reported no limit.
    case connected(hasQuota: Bool)

    var isTrackable: Bool {
        if case .connected = self { return true }
        return false
    }
}

// MARK: - Cached usage (for the widget and offline support)

struct CachedAntigravityUsage: Codable, Equatable {
    let usage: AntigravityUsageResponse
    let fetchDate: Date
}

// MARK: - Tier

/// The account's tier as agy's ACP server names it when a session opens
/// (`session/new`'s `_meta.antigravity.tier`: "Google AI Ultra", "Antigravity
/// Starter Quota"). `agy usage` does not carry it. See
/// `AntigravityCLIClient.fetchTier()` for how it is read.
enum AntigravityTier {
    /// What one tier check learned from the server's answer lines: the
    /// session to delete afterwards, and the tier's name.
    struct Probe: Equatable, Sendable {
        var sessionId: String?
        var tierName: String?
        /// The server refused the session: agy is signed out.
        var needsSignIn = false
    }

    /// The `id` of the `session/new` request, whose answer carries the tier.
    static let sessionRequestID = 2

    /// Reads the answer to `session/new` out of the JSON-RPC lines the
    /// server printed. Pure; lines that are not JSON are skipped.
    static func parse(_ output: Data) -> Probe? {
        for line in String(decoding: output, as: UTF8.self).split(whereSeparator: \.isNewline) {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  (object["id"] as? Int) == sessionRequestID else { continue }
            if let error = object["error"] as? [String: Any] {
                let message = (error["message"] as? String ?? "").lowercased()
                return Probe(needsSignIn: message.contains("authentication") || message.contains("sign in"))
            }
            let result = object["result"] as? [String: Any]
            let meta = (result?["_meta"] as? [String: Any])?["antigravity"] as? [String: Any]
            let name = ((meta?["tier"] as? [String: Any])?["name"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return Probe(sessionId: result?["sessionId"] as? String,
                         tierName: name?.isEmpty == false ? name : nil)
        }
        return nil
    }

    /// The tier as a badge says it, as short as the other providers' ("Max
    /// 5x", "BUSINESS", "Power Usage"): the brand in front and a trailing
    /// "Quota" or "Tier" go ("Google AI Ultra" → "Ultra", "Antigravity
    /// Starter Quota" → "Starter").
    static func shortLabel(_ name: String) -> String {
        var label = name.trimmingCharacters(in: .whitespaces)
        for prefix in ["Google AI ", "Google ", "Antigravity "]
        where label.lowercased().hasPrefix(prefix.lowercased()) && label.count > prefix.count {
            label = String(label.dropFirst(prefix.count))
            break
        }
        for suffix in [" Quota", " Tier"]
        where label.lowercased().hasSuffix(suffix.lowercased()) && label.count > suffix.count {
            label = String(label.dropLast(suffix.count))
            break
        }
        return label
    }
}
