import Foundation

/// `agy usage --json` answers. `subscribedJSON` and `notSignedInStdout` are
/// verbatim captures from agy 1.5.25 (Dec 7, 2026); the others are built on
/// the same shape.
enum AntigravityFixtures {
    /// 2026-12-15T02:30:27Z: the capture's reset.
    static let resetDate = Date(timeIntervalSince1970: 1_797_301_827)
    /// Six days before it, a day into the week.
    static let now = Date(timeIntervalSince1970: 1_796_783_427)

    static let subscribedJSON = """
    {"conversation_id":"","status":"SUCCESS","response":"Gemini Models\\tWeekly Limit Remaining\\t99%\\t2026-12-15T02:30:27Z\\n","duration_seconds":0,"num_turns":0,"usage":{"input_tokens":0,"output_tokens":0,"thinking_tokens":0,"cache_read_tokens":0,"total_tokens":0},"command":{"name":"usage","data":{"description":"Within each group, models share a weekly limit. Quota is consumed proportionally to the cost of the tokens. Thus, limits will last longer with shorter tasks or using more cost-effective models. Your weekly limit is tied directly to your individual tier.","groups":[{"name":"Gemini Models","description":"Models within this group: Gemini 4 Hydrogen","buckets":[{"id":"gemini-weekly","name":"Weekly Limit Remaining","description":"You have used some of your weekly limit, it will fully refresh in 6 days, 23 hours.","window":"weekly","remaining_fraction":0.9891999959945679,"reset_time":"2026-12-15T02:30:27Z"}]}]}}}
    """

    /// Verbatim from agy 1.5.26 on Dec 7, 2026 (Mac Studio): a 5-hour limit
    /// beside the week, and a second model group nobody has used yet, whose
    /// limits reset at the Unix epoch.
    static let fiveHourAndSecondGroupJSON = """
    {"conversation_id":"","status":"SUCCESS","response":"Gemini Models\\tWeekly Limit Remaining\\t99%\\t2026-12-15T02:43:38Z\\nGemini Models\\tFive Hour Limit Remaining\\t98%\\t2026-12-08T07:43:38Z\\nClaude and GPT models\\tWeekly Limit Remaining\\t100%\\t1970-01-01T00:00:00Z\\nClaude and GPT models\\tFive Hour Limit Remaining\\t100%\\t1970-01-01T00:00:00Z\\n","duration_seconds":0,"num_turns":0,"usage":{"input_tokens":0,"output_tokens":0,"thinking_tokens":0,"cache_read_tokens":0,"total_tokens":0},"command":{"name":"usage","data":{"description":"Within each group, models share a weekly limit and a 5-hour limit. Quota is consumed proportionally to the cost of the tokens. Thus, limits will last longer with shorter tasks or using more cost-effective models. The 5-hour limit smooths out aggregate demand to fairly distribute global capacity across all users, while your weekly limit is tied directly to your individual tier.","groups":[{"name":"Gemini Models","description":"Models within this group: Gemini 4 Neon, Gemini 4 Carbon, Gemini 4 Hydrogen, Orchestrator (Neon), Orchestrator (Carbon), Orchestrator (Argon)","buckets":[{"id":"gemini-weekly","name":"Weekly Limit Remaining","description":"You have used some of your weekly limit, it will fully refresh in 6 days, 22 hours.","window":"weekly","remaining_fraction":0.9945206642150879,"reset_time":"2026-12-15T02:43:38Z"},{"id":"gemini-5h","name":"Five Hour Limit Remaining","description":"You have used some of your 5-hour limit, it will fully refresh in 3 hours, 32 minutes.","window":"5h","remaining_fraction":0.9780826568603516,"reset_time":"2026-12-08T07:43:38Z"}]},{"name":"Claude and GPT models","description":"Models within this group: Claude Opus 5.5, Claude Sonnet 5.5","buckets":[{"id":"3p-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"},{"id":"3p-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"}]}]}}}
    """

    /// Over the limit: nothing left.
    static let exhaustedJSON = """
    {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-weekly","window":"weekly","remaining_fraction":0,"reset_time":"2026-12-15T02:30:27Z"}]}]}}}
    """

    /// Two model groups, a daily bucket, and a window name not seen yet.
    static let twoGroupsJSON = """
    {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-weekly","window":"weekly","remaining_fraction":0.75,"reset_time":"2026-12-15T02:30:27Z"},{"id":"gemini-daily","window":"daily","remaining_fraction":0.5,"reset_time":"2026-12-08T00:00:00.000Z"}]},{"name":"Other Models","buckets":[{"id":"other-weekly","window":"weekly","remaining_fraction":0.1,"reset_time":"2026-12-15T02:30:27Z"},{"id":"other-quarterly","window":"quarterly","remaining_fraction":0.9,"reset_time":"2027-01-01T00:00:00Z"}]}]}}}
    """

    /// Signed in, but no limit reported.
    static let noQuotaJSON = """
    {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[]}}}
    """

    /// What the CLI prints, on exit 1, with no login.
    static let notSignedInStdout = "Error: Please sign in to view account usage. Launch the CLI without arguments to sign in.\n"

    static func decode(_ json: String) -> AntigravityUsageResponse {
        // swiftlint:disable:next force_try
        try! JSONDecoder().decode(AntigravityUsageResponse.self, from: Data(json.utf8))
    }
}
