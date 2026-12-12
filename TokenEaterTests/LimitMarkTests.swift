import Testing
import Foundation

/// Which dashboard cards say a limit is reached: the card of the window that
/// hit it, not a line over the whole column.
@Suite("Limit mark")
struct LimitMarkTests {

    private func window(_ kind: RateWindowKind, _ used: Double, seconds: TimeInterval) -> RateWindowSnapshot {
        RateWindowSnapshot.make(
            kind: kind, usedPercent: used,
            resetDate: Date().addingTimeInterval(3600), windowDuration: seconds, isIdle: false
        )
    }

    private var session: RateWindowSnapshot { window(.session, 100, seconds: 18_000) }
    private var week: RateWindowSnapshot { window(.weekly, 40, seconds: 604_800) }

    @Test("A window is at its limit from 100%")
    func atLimit() {
        #expect(window(.session, 100, seconds: 18_000).isAtLimit)
        #expect(window(.session, 104, seconds: 18_000).isAtLimit)
        #expect(!window(.session, 99.6, seconds: 18_000).isAtLimit)
    }

    @Test("Only the windows at their cap wear the mark")
    func marksTheWindowAtItsCap() {
        let windows = [session, week]
        #expect(RateWindowSnapshot.limitMarked(windows: windows, hero: session, limitReached: true)
                == [session.id])
        // The week is the glance card, the session a small card: the mark
        // follows the window, not the card's size.
        #expect(RateWindowSnapshot.limitMarked(windows: windows, hero: week, limitReached: true)
                == [session.id])
        let both = [session, window(.weekly, 100, seconds: 604_800)]
        #expect(RateWindowSnapshot.limitMarked(windows: both, hero: session, limitReached: true).count == 2)
    }

    @Test("No limit reported, no mark, whatever the numbers")
    func noLimitNoMark() {
        #expect(RateWindowSnapshot.limitMarked(windows: [session, week], hero: session, limitReached: false).isEmpty)
    }

    @Test("A limit no window accounts for shows on the glance card")
    func accountLimitGoesToTheGlanceCard() {
        // Codex can refuse requests with every window under 100%.
        let low = window(.session, 60, seconds: 18_000)
        #expect(RateWindowSnapshot.limitMarked(windows: [low, week], hero: low, limitReached: true)
                == [low.id])
        #expect(RateWindowSnapshot.limitMarked(windows: [], hero: nil, limitReached: true).isEmpty)
    }
}
