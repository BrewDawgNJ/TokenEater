import Testing
import Foundation

/// The rules of dragging cards on the home page: a drop on a row makes the
/// card a sibling there, a drop above or below a row gives it a row of its
/// own, and nothing the user arranged is lost when a card comes and goes.
@Suite("Dashboard arrangement")
struct DashboardArrangementTests {

    private static let hero = DashboardCard.hero
    private static let weekly = DashboardCard.tile("weekly")
    private static let fable = DashboardCard.tile("fable")
    private static let sonnet = DashboardCard.tile("sonnet")
    private static let session = DashboardCard.pacing("session")
    private static let week = DashboardCard.pacing("weekly")
    private static let footer = DashboardCard.footer

    private static let column: [[String]] = [[hero], [weekly, fable], [session], [week], [footer]]

    // MARK: - Ids

    @Test("Card ids round-trip through their kind, and junk has none")
    func cardKinds() {
        #expect(DashboardCard.kind(of: Self.hero) == .hero)
        #expect(DashboardCard.kind(of: Self.fable) == .tile("fable"))
        #expect(DashboardCard.kind(of: Self.session) == .pacing("session"))
        #expect(DashboardCard.kind(of: DashboardCard.extraCredits) == .extraCredits)
        #expect(DashboardCard.kind(of: Self.footer) == .footer)
        for bad in ["", "tile:", "pacing:", "Hero", "block:hero"] {
            #expect(DashboardCard.kind(of: bad) == nil)
        }
    }

    @Test("A section alone on its page and the same section in All keep two layouts")
    func storageKeys() {
        #expect(DashboardArrangement.storageKey(section: .codex, solo: false) == "all/codex")
        #expect(DashboardArrangement.storageKey(section: .codex, solo: true) == "solo/codex")
        #expect(DashboardArrangement.storageKey(section: .claude(.main), solo: false) == "all/main")
    }

    // MARK: - Rows

    @Test("The automatic rows are the page as it has always been")
    func automaticRows() {
        let blocks: [(block: DashboardBlock, cards: [String])] = [
            (.hero, [Self.hero]),
            (.windows, [Self.weekly, Self.sonnet, Self.fable]),
            (.pacing, [Self.session, Self.week]),
            (.extraCredits, []),
            (.footer, [Self.footer]),
        ]
        // A column that shares the page: two small cards a row, pacing stacked.
        #expect(DashboardArrangement.automaticRows(blocks: blocks, tilesPerRow: 2, pacingAbreast: false)
                == [[Self.hero], [Self.weekly, Self.sonnet], [Self.fable], [Self.session], [Self.week], [Self.footer]])
        // A section with the page: three a row, pacing side by side.
        #expect(DashboardArrangement.automaticRows(blocks: blocks, tilesPerRow: 3, pacingAbreast: true)
                == [[Self.hero], [Self.weekly, Self.sonnet, Self.fable], [Self.session, Self.week], [Self.footer]])
    }

    @Test("Nothing stored draws the automatic rows")
    func nothingStored() {
        #expect(DashboardArrangement.fullRows(stored: nil, automatic: Self.column) == Self.column)
    }

    @Test("A card that appears lands under its neighbour in the automatic order")
    func newCardLandsByItsNeighbour() {
        let stored = [[Self.footer], [Self.weekly, Self.fable], [Self.hero]]
        let automatic = [[Self.hero], [Self.weekly, Self.sonnet], [Self.fable], [Self.footer]]
        // Sonnet follows Weekly in the automatic order: a row under Weekly's.
        #expect(DashboardArrangement.fullRows(stored: stored, automatic: automatic)
                == [[Self.footer], [Self.weekly, Self.fable], [Self.sonnet], [Self.hero]])
        // With nothing before it that is placed, it goes first.
        #expect(DashboardArrangement.fullRows(stored: [[Self.footer]], automatic: [[Self.hero], [Self.footer]])
                == [[Self.hero], [Self.footer]])
    }

    @Test("A card that is gone keeps its place and draws nothing")
    func absentCardKeepsItsPlace() {
        let stored = [[Self.session, Self.weekly], [Self.hero], [Self.week]]
        // No pace today (a login that stopped answering).
        let automatic = [[Self.hero], [Self.weekly]]
        let full = DashboardArrangement.fullRows(stored: stored, automatic: automatic)
        #expect(full == stored)
        #expect(DashboardArrangement.visibleRows(full, available: Set(automatic.flatMap { $0 }))
                == [[Self.weekly], [Self.hero]])
    }

    @Test("Repeated ids and empty rows in a stored layout are dropped")
    func storedRowsAreCleaned() {
        let stored = [[Self.hero, Self.hero], [], [Self.weekly], [Self.hero]]
        #expect(DashboardArrangement.fullRows(stored: stored, automatic: [[Self.hero], [Self.weekly]])
                == [[Self.hero], [Self.weekly]])
    }

    // MARK: - Moving

    @Test("A drop on a row makes the card a sibling there")
    func besideJoinsTheRow() {
        #expect(DashboardArrangement.moving(Self.session, to: .beside(anchor: Self.fable, after: true), in: Self.column)
                == [[Self.hero], [Self.weekly, Self.fable, Self.session], [Self.week], [Self.footer]])
        #expect(DashboardArrangement.moving(Self.session, to: .beside(anchor: Self.weekly, after: false), in: Self.column)
                == [[Self.hero], [Self.session, Self.weekly, Self.fable], [Self.week], [Self.footer]])
        // Two single cards make a row of two.
        #expect(DashboardArrangement.moving(Self.week, to: .beside(anchor: Self.session, after: true), in: Self.column)
                == [[Self.hero], [Self.weekly, Self.fable], [Self.session, Self.week], [Self.footer]])
    }

    @Test("Siblings change places inside their row")
    func besideReordersSiblings() {
        #expect(DashboardArrangement.moving(Self.fable, to: .beside(anchor: Self.weekly, after: false), in: Self.column)
                == [[Self.hero], [Self.fable, Self.weekly], [Self.session], [Self.week], [Self.footer]])
    }

    @Test("A drop above or below a row gives the card a row of its own there")
    func ownRow() {
        #expect(DashboardArrangement.moving(Self.week, to: .ownRow(anchor: Self.hero, below: false), in: Self.column)
                == [[Self.week], [Self.hero], [Self.weekly, Self.fable], [Self.session], [Self.footer]])
        #expect(DashboardArrangement.moving(Self.hero, to: .ownRow(anchor: Self.footer, below: true), in: Self.column)
                == [[Self.weekly, Self.fable], [Self.session], [Self.week], [Self.footer], [Self.hero]])
    }

    @Test("A sibling leaves its row for one of its own, above or below it")
    func siblingLeavesItsRow() {
        #expect(DashboardArrangement.moving(Self.weekly, to: .ownRow(anchor: Self.weekly, below: true), in: Self.column)
                == [[Self.hero], [Self.fable], [Self.weekly], [Self.session], [Self.week], [Self.footer]])
        #expect(DashboardArrangement.moving(Self.fable, to: .ownRow(anchor: Self.weekly, below: false), in: Self.column)
                == [[Self.hero], [Self.fable], [Self.weekly], [Self.session], [Self.week], [Self.footer]])
    }

    @Test("Moves that change nothing, or name unknown cards, return the rows as they were")
    func noOps() {
        let rows = Self.column
        #expect(DashboardArrangement.moving(Self.hero, to: .beside(anchor: Self.hero, after: true), in: rows) == rows)
        #expect(DashboardArrangement.moving(Self.hero, to: .ownRow(anchor: Self.hero, below: true), in: rows) == rows)
        #expect(DashboardArrangement.moving(Self.session, to: .ownRow(anchor: Self.week, below: false), in: rows) == rows)
        #expect(DashboardArrangement.moving("tile:gone", to: .beside(anchor: Self.hero, after: true), in: rows) == rows)
        #expect(DashboardArrangement.moving(Self.hero, to: .beside(anchor: "tile:gone", after: true), in: rows) == rows)
    }

    @Test("A move keeps every card exactly once")
    func movesKeepEveryCard() {
        let cards = Self.column.flatMap { $0 }
        for card in cards {
            for anchor in cards {
                for flag in [true, false] {
                    for target in [DashboardArrangement.Target.beside(anchor: anchor, after: flag),
                                   .ownRow(anchor: anchor, below: flag)] {
                        let moved = DashboardArrangement.moving(card, to: target, in: Self.column)
                        #expect(moved.flatMap { $0 }.sorted() == cards.sorted())
                        #expect(moved.allSatisfy { !$0.isEmpty })
                    }
                }
            }
        }
    }

    // MARK: - Widths

    @Test("A row needs every card's minimum, line by line")
    func rowWidths() {
        let row = [Self.weekly, Self.fable, Self.session]
        #expect(DashboardArrangement.lines(row, perLine: 2) == [[Self.weekly, Self.fable], [Self.session]])
        #expect(DashboardArrangement.minimumWidth(of: row, perLine: 3, spacing: 12, glance: false) == 324)
        #expect(DashboardArrangement.minimumWidth(of: row, perLine: 2, spacing: 12, glance: false) == 212)
        #expect(DashboardArrangement.minimumWidth(of: row, perLine: 1, spacing: 12, glance: false) == 0)
        // In the top row the same cards draw large and need more each.
        #expect(DashboardArrangement.minimumWidth(of: row, perLine: 3, spacing: 12, glance: true) == 534)
        #expect(DashboardArrangement.minimumWidth(of: [Self.weekly, Self.footer], perLine: 2, spacing: 12, glance: true) == 282)
    }

    @Test("A row holds its cards on one line only while each keeps its minimum")
    func rowsNeedRoom() {
        let rows = [[Self.hero], [Self.weekly, Self.session], [Self.fable, Self.week, Self.footer]]
        #expect(DashboardArrangement.rowFits(of: Self.session, in: rows, width: 220, spacing: 12))
        #expect(!DashboardArrangement.rowFits(of: Self.week, in: rows, width: 220, spacing: 12))
        #expect(DashboardArrangement.rowFits(of: Self.week, in: rows, width: 324, spacing: 12))
        // The same pair in the top row draws large: 170 each.
        let top = [[Self.weekly, Self.session], [Self.hero]]
        #expect(!DashboardArrangement.rowFits(of: Self.session, in: top, width: 220, spacing: 12))
        #expect(DashboardArrangement.rowFits(of: Self.session, in: top, width: 352, spacing: 12))
        #expect(!DashboardArrangement.rowFits(of: "tile:gone", in: rows, width: 900, spacing: 12))
    }

    // MARK: - Formats

    @Test("The top row draws large, whichever cards sit there; the rest draw small")
    func topRowIsTheGlanceRow() {
        // As the page has always been: the glance card alone on top.
        #expect(DashboardArrangement.glanceCards(in: Self.column) == [Self.hero])
        // A small card moved above it takes the format, and the glance card
        // below gives it up.
        let moved = DashboardArrangement.moving(Self.weekly, to: .ownRow(anchor: Self.hero, below: false), in: Self.column)
        #expect(DashboardArrangement.glanceCards(in: moved) == [Self.weekly])
        // A pacing card has the format too; siblings in the top row share it.
        #expect(DashboardArrangement.glanceCards(in: [[Self.session, Self.hero], [Self.weekly]])
                == [Self.session, Self.hero])
        // The footer and Extra Credits have one format.
        #expect(DashboardArrangement.glanceCards(in: [[Self.footer, DashboardCard.extraCredits], [Self.hero]]).isEmpty)
        #expect(DashboardArrangement.glanceCards(in: []).isEmpty)
    }

    // MARK: - Drop

    /// A 220-wide column: hero, two tiles abreast, two pacing cards, footer.
    private static let frames: [String: CGRect] = [
        hero: CGRect(x: 0, y: 0, width: 220, height: 200),
        weekly: CGRect(x: 0, y: 212, width: 104, height: 124),
        fable: CGRect(x: 116, y: 212, width: 104, height: 124),
        session: CGRect(x: 0, y: 348, width: 220, height: 110),
        week: CGRect(x: 0, y: 470, width: 220, height: 110),
        footer: CGRect(x: 0, y: 592, width: 220, height: 28),
    ]

    private func drop(_ card: String, x: CGFloat, y: CGFloat, width: CGFloat = 220) -> DashboardArrangement.Drop? {
        DashboardArrangement.drop(
            of: card, at: CGPoint(x: x, y: y),
            rows: Self.column, frames: Self.frames, width: width, spacing: 12
        )
    }

    @Test("Over the middle of a row the card becomes a sibling, on the side the pointer is")
    func dropOnRow() {
        // Weekly pacing over the right half of Session pacing.
        let right = drop(Self.week, x: 180, y: 400)
        #expect(right?.target == .beside(anchor: Self.session, after: true))
        #expect(right?.indicator == CGRect(x: 224.5, y: 348, width: 3, height: 110))
        let left = drop(Self.week, x: 40, y: 400)
        #expect(left?.target == .beside(anchor: Self.session, after: false))
        #expect(left?.indicator == CGRect(x: -7.5, y: 348, width: 3, height: 110))
    }

    @Test("Near a row's edge, or in the gap, the card gets a row of its own")
    func dropBetweenRows() {
        // The footer over the top edge of the tiles row.
        let above = drop(Self.footer, x: 60, y: 216)
        #expect(above?.target == .ownRow(anchor: Self.weekly, below: false))
        #expect(above?.indicator == CGRect(x: 0, y: 204.5, width: 220, height: 3))
        // In the gap under the hero: the nearest row is the hero's.
        #expect(drop(Self.footer, x: 60, y: 203)?.target == .ownRow(anchor: Self.hero, below: true))
        // Past the last row.
        #expect(drop(Self.hero, x: 60, y: 900)?.target == .ownRow(anchor: Self.footer, below: true))
    }

    @Test("A row with no room for one more only offers above and below")
    func dropOnFullRow() {
        // Two tiles fill a 220 column: a third card cannot join them.
        #expect(drop(Self.session, x: 60, y: 260)?.target == .ownRow(anchor: Self.weekly, below: false))
        #expect(drop(Self.week, x: 60, y: 300)?.target == .ownRow(anchor: Self.weekly, below: true))
        // In a wider section it can.
        #expect(drop(Self.session, x: 60, y: 300, width: 400)?.target
                == .beside(anchor: Self.weekly, after: true))
    }

    @Test("A card that would draw large in the top row needs the room for it")
    func dropIntoTheTopRow() {
        // Beside the glance card both draw large: 352 wide, not the 282 a
        // small card beside it would take.
        #expect(drop(Self.weekly, x: 180, y: 100, width: 300)?.target == .ownRow(anchor: Self.hero, below: true))
        #expect(drop(Self.weekly, x: 180, y: 100, width: 360)?.target == .beside(anchor: Self.hero, after: true))
        // The glance card moved down draws small, so it fits beside a
        // small card in a narrow column.
        #expect(drop(Self.hero, x: 180, y: 400)?.target == .beside(anchor: Self.session, after: true))
    }

    @Test("Siblings change places by a drop on the other side of their neighbour")
    func dropReordersSiblings() {
        #expect(drop(Self.fable, x: 20, y: 270)?.target == .beside(anchor: Self.weekly, after: false))
        // Already after Weekly: nothing to do.
        #expect(drop(Self.fable, x: 90, y: 270) == nil)
    }

    @Test("A drop that would leave the card where it is draws no line")
    func dropInPlace() {
        #expect(drop(Self.session, x: 100, y: 400) == nil)
        // The gap right under its own row: below itself, or above its neighbour.
        #expect(drop(Self.session, x: 100, y: 462) == nil)
        #expect(drop(Self.session, x: 100, y: 474) == nil)
    }

    // MARK: - Sections

    private static let sections = ["main", "acct-work", "codex"]

    @Test("Side by side, a section lands before or after the one the pointer is over")
    func sectionDropInRow() {
        let frames: [String: CGRect] = [
            "main": CGRect(x: 0, y: 0, width: 300, height: 600),
            "acct-work": CGRect(x: 316, y: 0, width: 300, height: 500),
            "codex": CGRect(x: 632, y: 0, width: 300, height: 400),
        ]
        let last = DashboardArrangement.sectionDrop(
            of: "main", at: CGPoint(x: 900, y: 50), order: Self.sections, frames: frames, spacing: 16
        )
        #expect(last?.order == ["acct-work", "codex", "main"])
        #expect(last?.indicator == CGRect(x: 938.5, y: 0, width: 3, height: 400))
        let between = DashboardArrangement.sectionDrop(
            of: "codex", at: CGPoint(x: 330, y: 50), order: Self.sections, frames: frames, spacing: 16
        )
        #expect(between?.order == ["main", "codex", "acct-work"])
        // Over itself, or on the side it already is: nothing.
        #expect(DashboardArrangement.sectionDrop(
            of: "main", at: CGPoint(x: 100, y: 50), order: Self.sections, frames: frames, spacing: 16
        ) == nil)
        #expect(DashboardArrangement.sectionDrop(
            of: "main", at: CGPoint(x: 330, y: 50), order: Self.sections, frames: frames, spacing: 16
        ) == nil)
    }

    @Test("Stacked, a section lands above or below the one the pointer is over")
    func sectionDropStacked() {
        let frames: [String: CGRect] = [
            "main": CGRect(x: 0, y: 0, width: 900, height: 300),
            "acct-work": CGRect(x: 0, y: 332, width: 900, height: 300),
            "codex": CGRect(x: 0, y: 664, width: 900, height: 300),
        ]
        let drop = DashboardArrangement.sectionDrop(
            of: "codex", at: CGPoint(x: 400, y: 100), order: Self.sections, frames: frames, spacing: 32
        )
        #expect(drop?.order == ["codex", "main", "acct-work"])
        #expect(drop?.indicator == CGRect(x: 0, y: -17.5, width: 900, height: 3))
    }
}
