import Foundation

/// `muse usage --json` payloads.
///
/// `noUsageJSON` is a verbatim capture (Muse 1.4.25, 2026-12-07). The
/// subscribed shape is synthetic: built field for field from the
/// `SubscriptionUsage` type in Muse's own exported wire schema
/// (`muse schema generate-ts`), because no account at hand had usage in its
/// window when this was written. The tier id is a placeholder.
enum MuseFixtures {

    /// 2026-12-07 12:00:00 UTC. Every stamp below is relative to it so tests
    /// can pin `now` and get stable countdowns and pacing.
    static let now = Date(timeIntervalSince1970: 1_796_644_800)
    static let nowMs: Int64 = 1_796_644_800_000

    /// 42% of a 5-hour window resetting in 2h, 18% of the week resetting in 3d.
    static let subscribedJSON = """
    {"schemaVersion":1,"allowance":{"observedAtMs":\(nowMs),"tier":"muse_pro",\
    "window":{"usedPercent":42,"resetsAtMs":\(nowMs + 2 * 3_600_000),"windowDurationMins":300},\
    "weekly":{"usedPercent":18,"resetsAtMs":\(nowMs + 3 * 86_400_000)}},"reason":null,"hint":null}
    """

    /// Over quota: Muse reports percentages above 100 verbatim.
    static let overQuotaJSON = """
    {"schemaVersion":1,"allowance":{"observedAtMs":\(nowMs),"tier":"muse_pro",\
    "window":{"usedPercent":104,"resetsAtMs":\(nowMs + 40 * 60_000),"windowDurationMins":300},\
    "weekly":{"usedPercent":61,"resetsAtMs":\(nowMs + 2 * 86_400_000)}}}
    """

    /// A window that has not started: nothing used, the whole 5 hours ahead.
    static let idleWindowJSON = """
    {"schemaVersion":1,"allowance":{"observedAtMs":\(nowMs),"tier":"muse_pro",\
    "window":{"usedPercent":0,"resetsAtMs":\(nowMs + 300 * 60_000),"windowDurationMins":300},\
    "weekly":{"usedPercent":5,"resetsAtMs":\(nowMs + 6 * 86_400_000)}}}
    """

    /// Verbatim capture: a subscriber before the first turn of a new window.
    /// Verbatim from Muse 1.4.25 on Dec 7, 2026: a display-name tier, `asOfMs`,
    /// and no duration on the window.
    static let liveSubscribedJSON = """
    {"schemaVersion":1,"allowance":{"tier":"Muse Code Power Usage","window":{"usedPercent":1,"resetsAtMs":1796712345000},"weekly":{"usedPercent":0,"resetsAtMs":1797206400000},"asOfMs":1796694656514,"source":"mint"},"reason":null,"hint":null}
    """

    static let noUsageJSON = """
    {"schemaVersion":1,"allowance":null,"reason":"server_sent_no_usage","hint":"the server sent no usage data for this subscription; this can happen before your first use in a new window"}
    """

    static let noAllowanceJSON = """
    {"schemaVersion":1,"allowance":null,"reason":"no_allowance","hint":"this login has no subscription allowance"}
    """

    static let apiKeyJSON = """
    {"schemaVersion":1,"allowance":null,"reason":"api_key","hint":"usage is not available for API-key logins"}
    """

    /// What the CLI prints, on exit 1, with no login.
    static let notLoggedInStderr = "muse usage: not logged in: run `muse login` first\n"

    static func decode(_ json: String) -> MuseUsageResponse {
        // swiftlint:disable:next force_try
        try! JSONDecoder().decode(MuseUsageResponse.self, from: Data(json.utf8))
    }
}
