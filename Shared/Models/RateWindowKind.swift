import Foundation

/// What a provider's rate-limit window represents (Codex, Muse), derived from
/// its duration rather than its position in the payload.
///
/// For Codex this distinction is load-bearing: the API's `primary_window` is the 5h
/// session window on `plus` / `pro`, but the *weekly* one on plans that have no
/// session window at all (`prolite` returns a 604 800 s primary and a null
/// secondary). Anything keyed on "primary means session" mislabels those
/// accounts and gives them the wrong notification cadence.
enum RateWindowKind: String, Codable, CaseIterable, Sendable {
    /// Short rolling window, 5 h in every payload observed so far.
    case session
    /// Long rolling window, 7 days in every payload observed so far.
    case weekly
    /// Neither shape (a 12 h, monthly or yearly window, say). Defensive:
    /// renders with a duration-derived label instead of being dropped, so a new
    /// backend window still shows up.
    case other

    /// Boundaries are deliberately wide around 5 h and 7 days, so a backend
    /// tweak of either does not flip the classification. The weekly band is
    /// still closed on both sides: a 30-day or 365-day window is not a week,
    /// and calling it "Weekly" would also route it to weekly notifications.
    static func classify(seconds: Int) -> RateWindowKind {
        if seconds <= 0 { return .other }
        if seconds <= 6 * 3600 { return .session }
        if (5 * 86_400)...(10 * 86_400) ~= seconds { return .weekly }
        return .other
    }

    /// Short label for gauges and tiles: "5h", "Weekly", "12h", "30d".
    func label(for duration: TimeInterval) -> String {
        switch self {
        case .weekly:
            return String(localized: "codex.window.weekly")
        case .session, .other:
            let seconds = Int(duration)
            guard seconds > 0 else { return String(localized: "codex.window.unknown") }
            if seconds % 86_400 == 0, seconds >= 86_400 { return "\(seconds / 86_400)d" }
            if seconds >= 3600 { return "\(seconds / 3600)h" }
            return "\(max(1, seconds / 60))min"
        }
    }

    /// The name the glance card uses, which has to be the same word Claude's
    /// card uses for the same window or the two cards look like two designs.
    /// `label(for:)` stays as it is: "5h" is the right answer in the menu bar
    /// and the popover, where the label names a duration, not a concept.
    func heroLabel(for duration: TimeInterval) -> String {
        switch self {
        case .session: return String(localized: "dashboard.hero.window.session")
        case .weekly:  return String(localized: "dashboard.hero.window.weekly")
        case .other:   return label(for: duration)
        }
    }

    /// Whether a workweek pacing schedule applies. Intraday windows always
    /// measure on the calendar clock, matching how the Claude 5h bucket behaves.
    var isIntraday: Bool { self == .session }

    /// Which pacing quip family this window draws from.
    var messagePool: PacingMessagePool { self == .session ? .session : .weekly }

    /// Sort order for the UI: session first, then weekly, then anything else.
    var displayOrder: Int {
        switch self {
        case .session: return 0
        case .weekly: return 1
        case .other: return 2
        }
    }
}

/// View-facing snapshot of one rate window, published by the window-based
/// provider stores (`CodexUsageStore`, `MuseUsageStore`).
/// Everything the menu bar, dashboard and widget need, already formatted, so no
/// surface recomputes pacing or countdowns on its own.
struct RateWindowSnapshot: Equatable, Identifiable {
    let kind: RateWindowKind
    let pct: Int
    let utilization: Double
    let resetDate: Date?
    let windowDuration: TimeInterval
    let isIdle: Bool
    let relativeReset: String
    let absoluteReset: String
    let pacing: PacingResult?

    var id: String { "\(kind.rawValue)-\(Int(windowDuration))" }

    var label: String { kind.label(for: windowDuration) }
}

extension RateWindowSnapshot {
    /// The window is at its cap.
    var isAtLimit: Bool { utilization >= 100 }

    /// The windows whose dashboard cards wear the limit mark, by id.
    ///
    /// None while the provider reports no limit reached. Otherwise every
    /// window at its cap. When the provider says a limit is reached and no
    /// window is at 100% (Codex's flag is the account's, not a window's),
    /// the glance card's window carries it, so the state still shows on a
    /// card.
    static func limitMarked(
        windows: [RateWindowSnapshot],
        hero: RateWindowSnapshot?,
        limitReached: Bool
    ) -> Set<String> {
        guard limitReached else { return [] }
        let atLimit = windows.filter(\.isAtLimit).map(\.id)
        if !atLimit.isEmpty { return Set(atLimit) }
        return hero.map { [$0.id] } ?? []
    }

    /// The one place a provider's raw window becomes a snapshot: countdown
    /// strings and pacing are derived here, so Codex, Muse and any later
    /// window-based provider format and pace identically.
    static func make(
        kind: RateWindowKind,
        usedPercent: Double,
        resetDate: Date?,
        windowDuration: TimeInterval,
        isIdle: Bool,
        margin: Double = 10,
        schedule: PacingSchedule = .rolling,
        now: Date = Date()
    ) -> RateWindowSnapshot {
        // Session windows read like the Claude 5h bucket (a countdown), weekly
        // ones like the 7d bucket (a weekday + time).
        let formatted = kind == .session
            ? ResetCountdownFormatter.session(from: resetDate, now: now)
            : ResetCountdownFormatter.weekly(from: resetDate, now: now)

        let pacing: PacingResult? = resetDate.flatMap { reset in
            PacingCalculator.calculate(
                utilization: usedPercent,
                resetsAt: reset,
                windowDuration: windowDuration,
                isIntraday: kind.isIntraday,
                messagePool: kind.messagePool,
                margin: margin,
                now: now,
                activeDays: schedule.effectiveActiveDays,
                activeHours: schedule.effectiveHours
            )
        }

        return RateWindowSnapshot(
            kind: kind,
            pct: Int(usedPercent.rounded()),
            utilization: usedPercent,
            resetDate: resetDate,
            windowDuration: windowDuration,
            isIdle: isIdle,
            relativeReset: formatted.relative,
            absoluteReset: formatted.absolute,
            pacing: pacing
        )
    }
}

// MARK: - Notification bridging

extension RateWindowSnapshot {
    /// Adapts the window to the shape `NotificationService` evaluates, so Codex
    /// windows go through the same threshold and Smart Color logic as the
    /// Claude buckets instead of a parallel copy of it.
    var metricSnapshot: MetricSnapshot {
        MetricSnapshot(
            pct: pct,
            resetsAt: resetDate,
            windowDuration: windowDuration,
            utilization: utilization
        )
    }
}
