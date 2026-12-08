import Foundation

// MARK: - `muse usage --json`

/// What `muse usage --json` prints: one object, schema version 1.
///
/// TokenEater never reads Muse's credentials. The Muse CLI owns its login
/// (Meta OAuth, kept in the macOS Keychain) and answers this command itself,
/// so the only thing that crosses into TokenEater is this already-reduced
/// payload: two percentages, two reset stamps and a tier id.
///
/// `allowance` is null whenever there is nothing to chart, and `reason` then
/// says why (`server_sent_no_usage`, `no_allowance`, `api_key`). A logged-out
/// CLI does not print JSON at all: it exits 1 with a message, which
/// `MuseCLIClient` maps to `MuseCLIError.notLoggedIn`.
struct MuseUsageResponse: Codable, Equatable {
    let schemaVersion: Int?
    let allowance: MuseAllowance?
    let reason: String?
    let hint: String?

    enum CodingKeys: String, CodingKey {
        case schemaVersion
        case allowance
        case reason
        case hint
    }

    init(schemaVersion: Int? = 1, allowance: MuseAllowance?, reason: String? = nil, hint: String? = nil) {
        self.schemaVersion = schemaVersion
        self.allowance = allowance
        self.reason = reason
        self.hint = hint
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try? container.decode(Int.self, forKey: .schemaVersion)
        // A malformed allowance degrades to "no usage data" rather than
        // failing the whole refresh: the reason/hint pair still decodes.
        allowance = try? container.decode(MuseAllowance.self, forKey: .allowance)
        reason = try? container.decode(String.self, forKey: .reason)
        hint = try? container.decode(String.self, forKey: .hint)
    }

    /// Why there is nothing to chart, when there is nothing to chart.
    var emptyReason: MuseEmptyReason? {
        guard allowance == nil else { return nil }
        return MuseEmptyReason(rawReason: reason)
    }
}

/// The provider's subscription usage, verbatim from Muse's
/// `SubscriptionUsage` wire type: the current (5-hour-class) window and the
/// rolling week.
struct MuseAllowance: Codable, Equatable {
    /// When the Muse host received this observation, epoch milliseconds.
    let observedAtMs: Int64?
    /// The provider's subscription tier id, verbatim.
    let tier: String?
    let window: MuseUsageWindow?
    let weekly: MuseUsageWeekly?

    enum CodingKeys: String, CodingKey {
        case observedAtMs
        case asOfMs
        case tier
        case window
        case weekly
    }

    init(observedAtMs: Int64? = nil, tier: String? = nil, window: MuseUsageWindow?, weekly: MuseUsageWeekly?) {
        self.observedAtMs = observedAtMs
        self.tier = tier
        self.window = window
        self.weekly = weekly
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // The live CLI (1.4.25) names it `asOfMs`; the published schema
        // `observedAtMs`.
        observedAtMs = (try? container.decode(Int64.self, forKey: .observedAtMs))
            ?? (try? container.decode(Int64.self, forKey: .asOfMs))
        tier = try? container.decode(String.self, forKey: .tier)
        window = try? container.decode(MuseUsageWindow.self, forKey: .window)
        weekly = try? container.decode(MuseUsageWeekly.self, forKey: .weekly)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(observedAtMs, forKey: .observedAtMs)
        try container.encodeIfPresent(tier, forKey: .tier)
        try container.encodeIfPresent(window, forKey: .window)
        try container.encodeIfPresent(weekly, forKey: .weekly)
    }

    var observedAt: Date? {
        guard let observedAtMs, observedAtMs > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(observedAtMs) / 1000)
    }
}

/// The current usage window. `usedPercent` is an integer ≥ 0 verbatim from the
/// provider, and may exceed 100 when over quota.
struct MuseUsageWindow: Codable, Equatable {
    let usedPercent: Double
    let resetsAtMs: Int64?
    let windowDurationMins: Int

    enum CodingKeys: String, CodingKey {
        case usedPercent
        case resetsAtMs
        case windowDurationMins
    }

    init(usedPercent: Double, resetsAtMs: Int64?, windowDurationMins: Int) {
        self.usedPercent = usedPercent
        self.resetsAtMs = resetsAtMs
        self.windowDurationMins = windowDurationMins
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        usedPercent = (try? container.decode(Double.self, forKey: .usedPercent)) ?? 0
        resetsAtMs = try? container.decode(Int64.self, forKey: .resetsAtMs)
        // The live CLI (1.4.25) sends no duration for this window; Muse's
        // window is five hours, and a 0 would class it as no known window.
        let declared = (try? container.decode(Int.self, forKey: .windowDurationMins)) ?? 0
        windowDurationMins = declared > 0 ? declared : Self.defaultDurationMins
    }

    /// Muse's short window when the answer does not say: five hours.
    static let defaultDurationMins = 300

    var windowDuration: TimeInterval { TimeInterval(windowDurationMins * 60) }
    var resetDate: Date? { MuseUsageWindow.date(fromMs: resetsAtMs) }

    static func date(fromMs ms: Int64?) -> Date? {
        guard let ms, ms > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(ms) / 1000)
    }
}

/// The rolling weekly block: same semantics as the window, without a duration
/// (Muse documents it as a week).
struct MuseUsageWeekly: Codable, Equatable {
    let usedPercent: Double
    let resetsAtMs: Int64?

    enum CodingKeys: String, CodingKey {
        case usedPercent
        case resetsAtMs
    }

    init(usedPercent: Double, resetsAtMs: Int64?) {
        self.usedPercent = usedPercent
        self.resetsAtMs = resetsAtMs
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        usedPercent = (try? container.decode(Double.self, forKey: .usedPercent)) ?? 0
        resetsAtMs = try? container.decode(Int64.self, forKey: .resetsAtMs)
    }

    static let duration: TimeInterval = 7 * 86_400

    var resetDate: Date? { MuseUsageWindow.date(fromMs: resetsAtMs) }
}

// MARK: - Empty states

/// Why `muse usage` had nothing to chart. Known reasons get their own copy;
/// anything newer keeps Muse's own hint so a new state is still explained.
enum MuseEmptyReason: Equatable {
    /// Subscribed, but the server has not reported usage for the current window
    /// yet. Ordinary before the first turn of a new window.
    case noUsageYet
    /// Logged in without a subscription (pay-as-you-go or none).
    case noAllowance
    /// Signed in with an API key: no subscription windows to track.
    case apiKey
    case other(String)

    init(rawReason: String?) {
        switch rawReason {
        case "server_sent_no_usage": self = .noUsageYet
        case "no_allowance": self = .noAllowance
        case "api_key": self = .apiKey
        default: self = .other(rawReason ?? "")
        }
    }

    /// A subscriber who simply has no numbers yet is still a tracked account;
    /// the other reasons mean there is nothing to track at all.
    var isTrackable: Bool { self == .noUsageYet }
}

// MARK: - Connection state

/// What TokenEater last learned about Muse, from the binary's presence and the
/// CLI's own answer. Drives the Providers card copy and the auto-enable
/// decision; never carries a token, email or account id.
enum MuseAuthState: Equatable {
    /// No `muse` executable in any of the places `MuseCLIClient` looks.
    case notInstalled
    /// Installed, state not asked yet (nothing has run `muse usage`).
    case unknown
    /// `muse usage` said to run `muse login`.
    case notLoggedIn
    /// Logged in, but `reason` says there is nothing to track.
    case untrackable(MuseEmptyReason)
    /// Logged in with a subscription. `tier` is the verbatim tier id.
    case subscribed(tier: String?)

    var isInstalled: Bool { self != .notInstalled }

    var isTrackable: Bool {
        if case .subscribed = self { return true }
        return false
    }

    var tier: String? {
        guard case .subscribed(let tier) = self else { return nil }
        return tier
    }
}

/// A short, human label for Muse's verbatim tier id: `"muse_pro"` reads as
/// "Pro". Unknown ids are title-cased rather than hidden, so a new tier still
/// shows up on the plan badge.
enum MuseTierLabel {
    static func label(for tier: String?) -> String? {
        guard let tier, !tier.isEmpty else { return nil }
        let stripped = tier
            .replacingOccurrences(of: "muse_", with: "")
            .replacingOccurrences(of: "muse-", with: "")
        // The live CLI sends a display name ("Muse Code Power Usage"), the
        // schema an id ("muse_pro"): either way the product name goes, the
        // badge already sits under Muse.
        var parts = stripped.split(whereSeparator: { $0 == "_" || $0 == "-" || $0 == " " }).map(String.init)
        if parts.first?.lowercased() == "muse" { parts.removeFirst() }
        if parts.count > 1, parts.first?.lowercased() == "code" { parts.removeFirst() }
        let words = parts
            .map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }
        let joined = words.joined(separator: " ")
        return joined.isEmpty ? nil : joined
    }
}

// MARK: - Cached usage (for the widget and offline support)

struct CachedMuseUsage: Codable, Equatable {
    let usage: MuseUsageResponse
    let fetchDate: Date
}

/// What Muse's own session logs say about recent use, for a login whose
/// server sends no allowance (`server_sent_no_usage`). Token counts only:
/// with no limit known there is no percentage to draw, so the dashboard
/// shows these numbers instead of a 0% that would read as "unused".
///
/// Counted as History counts them (uncached input + cache writes + output,
/// see `MuseHistoryParser.Counts`), from History's own cache, so it costs
/// no extra parse.
struct MuseLocalActivity: Equatable, Sendable {
    /// The current hour and the four before it: Muse's window is five
    /// hours, and History's cache is hourly.
    let lastFiveHours: Int
    /// The seven days History's 7-day range covers.
    let lastSevenDays: Int
    /// Start of the latest hour with any tokens, nil when none in 24 hours.
    let lastActiveHour: Date?

    static let fiveHourBuckets = 5

    /// - Parameters:
    ///   - hourly: History's 24-hour buckets (one per hour).
    ///   - daily: History's 7-day buckets.
    static func make(hourly: [HistoryBucket], daily: [HistoryBucket], now: Date,
                     calendar: Calendar = .current) -> MuseLocalActivity {
        let currentHour = calendar.dateInterval(of: .hour, for: now)?.start ?? now
        let windowStart = currentHour.addingTimeInterval(-Double(fiveHourBuckets - 1) * 3600)
        let recent = hourly.filter { $0.date >= windowStart && $0.date <= now }
        return MuseLocalActivity(
            lastFiveHours: recent.reduce(0) { $0 + $1.totalActive },
            lastSevenDays: daily.reduce(0) { $0 + $1.totalActive },
            lastActiveHour: hourly.filter { $0.totalActive > 0 }.map(\.date).max()
        )
    }
}
