import Foundation
import CoreGraphics

/// The cards of one dashboard section, as an arrangement names them.
///
/// `DashboardBlock` orders whole blocks for every section of a mode. An
/// arrangement goes one level down: each card on its own, in rows the user
/// laid out by dragging on the page. Ids are plain strings so a card a later
/// build adds, or one a plan does not have today, survives a round trip.
enum DashboardCard {
    static let hero = "hero"
    static let extraCredits = "extraCredits"
    static let footer = "footer"

    private static let tilePrefix = "tile:"
    private static let pacingPrefix = "pacing:"

    /// A small window card: "weekly", "fable", a window provider's window.
    static func tile(_ id: String) -> String { tilePrefix + id }
    /// A pacing card: "session", "weekly", a window provider's window.
    static func pacing(_ id: String) -> String { pacingPrefix + id }

    enum Kind: Equatable, Sendable {
        case hero
        case tile(String)
        case pacing(String)
        case extraCredits
        case footer
    }

    /// Nil for an id this build would never have written.
    static func kind(of id: String) -> Kind? {
        switch id {
        case hero: return .hero
        case extraCredits: return .extraCredits
        case footer: return .footer
        default:
            if id.hasPrefix(tilePrefix), id.count > tilePrefix.count {
                return .tile(String(id.dropFirst(tilePrefix.count)))
            }
            if id.hasPrefix(pacingPrefix), id.count > pacingPrefix.count {
                return .pacing(String(id.dropFirst(pacingPrefix.count)))
            }
            return nil
        }
    }

    /// Whether a card has two formats: the glance one (its number at full
    /// size beside a ring, the tall card) and the small one. An arranged
    /// section picks by the row: the glance format in the top row, the small
    /// one anywhere else, so the top row of every section reads alike
    /// whichever card the user put there. The footer and the Extra Credits
    /// card have one format.
    static func hasGlanceFormat(_ id: String) -> Bool {
        switch kind(of: id) {
        case .hero, .tile, .pacing: return true
        case .extraCredits, .footer, .none: return false
        }
    }

    /// The narrowest a card may get and still sit beside another one. Below
    /// it the card's number or label would truncate, so a row that cannot
    /// give every card this much wraps, and a drop that would not fit is not
    /// offered. A card in its glance format (`glance`: the row is the top
    /// one) needs room for the large number.
    static func minimumWidth(of id: String, glance: Bool) -> CGFloat {
        switch kind(of: id) {
        case .hero, .tile, .pacing: return glance ? 170 : 100
        case .extraCredits: return 170
        case .footer, .none: return 100
        }
    }
}

/// A section's cards in rows, as the user arranged them on the page.
///
/// Three lists of rows are in play, all `[[card id]]`:
/// - **automatic**: what the page draws with nothing stored, from Studio's
///   block order and the section's width. It also says which cards exist
///   right now.
/// - **stored**: what the user arranged. It may name cards that are not on
///   screen today (a hidden block, a pace with no numbers, a limit the plan
///   lost); they keep their place for the day they come back.
/// - **visible**: the stored rows with only the cards that exist, plus the
///   cards that appeared since, each next to its neighbour in the automatic
///   order.
///
/// Pure, so every rule of the drag is unit tested; the views only draw rows
/// and report where the pointer is.
enum DashboardArrangement {
    /// Where a dragged card lands.
    enum Target: Equatable, Sendable {
        /// Into the anchor's row, right before or right after it.
        case beside(anchor: String, after: Bool)
        /// A row of its own, above or below the anchor's row.
        case ownRow(anchor: String, below: Bool)
    }

    /// The key an arrangement is stored under. A section arranged while it
    /// shares the page (All) and the same section alone on the page (its
    /// provider mode) are two layouts: one is a narrow column, the other has
    /// the window's width.
    static func storageKey(section: HomeSection, solo: Bool) -> String {
        (solo ? "solo/" : "all/") + section.storageID
    }

    // MARK: - Rows

    /// The automatic layout as explicit rows: the hero, then the small cards
    /// as the grid would wrap them, then the pacing cards side by side where
    /// the section has the page and stacked where it shares it.
    static func automaticRows(
        blocks: [(block: DashboardBlock, cards: [String])],
        tilesPerRow: Int,
        pacingAbreast: Bool
    ) -> [[String]] {
        var rows: [[String]] = []
        for entry in blocks where !entry.cards.isEmpty {
            switch entry.block {
            case .windows:
                rows.append(contentsOf: MetricsGridLayout.rows(entry.cards, maxPerRow: tilesPerRow))
            case .pacing where pacingAbreast:
                rows.append(entry.cards)
            default:
                rows.append(contentsOf: entry.cards.map { [$0] })
            }
        }
        return rows
    }

    /// The stored rows, completed: a card that exists and the stored rows do
    /// not name gets a row of its own right under the row of the card that
    /// precedes it in the automatic order (first when nothing precedes it).
    /// Cards that do not exist today stay where they were. With nothing
    /// stored, the automatic rows.
    static func fullRows(stored: [[String]]?, automatic: [[String]]) -> [[String]] {
        guard let stored else { return automatic }
        var seen = Set<String>()
        var rows: [[String]] = stored.compactMap { row in
            let unique = row.filter { seen.insert($0).inserted }
            return unique.isEmpty ? nil : unique
        }
        let order = automatic.flatMap { $0 }
        for (index, card) in order.enumerated() where !seen.contains(card) {
            let anchor = order[..<index].last { seen.contains($0) }
            if let anchor, let row = rows.firstIndex(where: { $0.contains(anchor) }) {
                rows.insert([card], at: row + 1)
            } else {
                rows.insert([card], at: 0)
            }
            seen.insert(card)
        }
        return rows
    }

    /// The rows to draw: only the cards that exist, no empty row.
    static func visibleRows(_ rows: [[String]], available: Set<String>) -> [[String]] {
        rows.compactMap { row in
            let shown = row.filter(available.contains)
            return shown.isEmpty ? nil : shown
        }
    }

    /// The cards drawn in their glance format: the ones in the top row that
    /// have one.
    static func glanceCards(in rows: [[String]]) -> Set<String> {
        Set((rows.first ?? []).filter(DashboardCard.hasGlanceFormat))
    }

    // MARK: - Moving

    /// The rows once `card` has moved to `target`. Unknown ids leave the
    /// rows as they are.
    static func moving(_ card: String, to target: Target, in rows: [[String]]) -> [[String]] {
        guard let source = rows.firstIndex(where: { $0.contains(card) }) else { return rows }
        var result = rows
        switch target {
        case .beside(let anchor, let after):
            guard anchor != card, rows.contains(where: { $0.contains(anchor) }) else { return rows }
            result[source].removeAll { $0 == card }
            guard let row = result.firstIndex(where: { $0.contains(anchor) }),
                  let column = result[row].firstIndex(of: anchor) else { return rows }
            result[row].insert(card, at: after ? column + 1 : column)
        case .ownRow(let anchor, let below):
            guard rows.contains(where: { $0.contains(anchor) }) else { return rows }
            result[source].removeAll { $0 == card }
            // Its own row is the anchor when a card leaves its siblings.
            let row = anchor == card ? source : (result.firstIndex { $0.contains(anchor) } ?? source)
            result.insert([card], at: below ? row + 1 : row)
        }
        return result.filter { !$0.isEmpty }
    }

    // MARK: - Widths

    /// A row cut into lines of `perLine` cards, in order.
    static func lines(_ row: [String], perLine: Int) -> [[String]] {
        let size = max(1, perLine)
        return stride(from: 0, to: row.count, by: size).map {
            Array(row[$0 ..< min($0 + size, row.count)])
        }
    }

    /// The narrowest section that still shows `row` with `perLine` cards
    /// abreast. One per line always fits. `glance` says the row is the top
    /// one, whose cards draw in their glance format.
    static func minimumWidth(of row: [String], perLine: Int, spacing: CGFloat, glance: Bool) -> CGFloat {
        guard perLine > 1 else { return 0 }
        return lines(row, perLine: perLine)
            .map { line in
                line.map { DashboardCard.minimumWidth(of: $0, glance: glance) }.reduce(0, +)
                    + spacing * CGFloat(line.count - 1)
            }
            .max() ?? 0
    }

    /// Whether the row `card` sits in, in `rows`, holds all its cards on one
    /// line in a section this wide.
    static func rowFits(of card: String, in rows: [[String]], width: CGFloat, spacing: CGFloat) -> Bool {
        guard let index = rows.firstIndex(where: { $0.contains(card) }) else { return false }
        let row = rows[index]
        return minimumWidth(of: row, perLine: row.count, spacing: spacing, glance: index == 0) <= width
    }

    // MARK: - Drop

    /// Where the drop line is drawn, and what the drop does.
    struct Drop: Equatable, Sendable {
        var target: Target
        /// The line, in the coordinate space the frames came in.
        var indicator: CGRect
    }

    /// Thickness of the drop line.
    static let indicatorThickness: CGFloat = 3

    /// What dropping `card` at `point` does, nil when it would change
    /// nothing.
    ///
    /// The pointer picks a row (the one it is over, else the nearest). Near
    /// the row's top or bottom edge the card gets a row of its own above or
    /// below; over the rest of the row it becomes a sibling, before or after
    /// the card it is nearest to. A row with no room for one more card on
    /// its line only offers above and below. Room is judged on the rows as
    /// the drop would leave them: a card that joins the top row, or whose
    /// leaving makes another row the top one, is measured in the format it
    /// would then have.
    ///
    /// - Parameters:
    ///   - rows: the visible rows.
    ///   - frames: each visible card's frame.
    ///   - width: the section's width.
    static func drop(
        of card: String,
        at point: CGPoint,
        rows: [[String]],
        frames: [String: CGRect],
        width: CGFloat,
        spacing: CGFloat
    ) -> Drop? {
        let placed: [(row: [String], rect: CGRect)] = rows.compactMap { row in
            let rects = row.compactMap { frames[$0] }
            guard let first = rects.first else { return nil }
            return (row, rects.dropFirst().reduce(first) { $0.union($1) })
        }
        guard let hit = placed.min(by: { verticalDistance(point.y, $0.rect) < verticalDistance(point.y, $1.rect) })
        else { return nil }
        let row = hit.row
        let rect = hit.rect

        let band = min(18, rect.height * 0.3)
        let others = row.filter { $0 != card }
        let inBand = point.y < rect.minY + band || point.y > rect.maxY - band

        var beside: Drop?
        if !inBand, let anchor = nearest(others, to: point, frames: frames), let frame = frames[anchor] {
            let after = point.x >= frame.midX
            let target = Target.beside(anchor: anchor, after: after)
            // Changing places inside a row needs no more room than it has.
            if row.contains(card)
                || rowFits(of: card, in: moving(card, to: target, in: rows), width: width, spacing: spacing) {
                let x = after ? frame.maxX + spacing / 2 : frame.minX - spacing / 2
                beside = Drop(
                    target: target,
                    indicator: CGRect(x: x - indicatorThickness / 2, y: frame.minY,
                                      width: indicatorThickness, height: frame.height)
                )
            }
        }
        let drop: Drop
        if let beside {
            drop = beside
        } else {
            let below = point.y >= rect.midY
            let y = below ? rect.maxY + spacing / 2 : rect.minY - spacing / 2
            drop = Drop(
                target: .ownRow(anchor: row[0], below: below),
                indicator: CGRect(x: rect.minX, y: y - indicatorThickness / 2,
                                  width: rect.width, height: indicatorThickness)
            )
        }
        // A drop that leaves every card where it is draws no line.
        guard moving(card, to: drop.target, in: rows) != rows else { return nil }
        return drop
    }

    private static func verticalDistance(_ y: CGFloat, _ rect: CGRect) -> CGFloat {
        if y < rect.minY { return rect.minY - y }
        if y > rect.maxY { return y - rect.maxY }
        return 0
    }

    private static func nearest(_ cards: [String], to point: CGPoint, frames: [String: CGRect]) -> String? {
        func distance(_ card: String) -> CGFloat {
            guard let frame = frames[card] else { return .greatestFiniteMagnitude }
            let dx = max(frame.minX - point.x, 0, point.x - frame.maxX)
            let dy = max(frame.minY - point.y, 0, point.y - frame.maxY)
            return dx * dx + dy * dy
        }
        return cards.filter { frames[$0] != nil }.min { distance($0) < distance($1) }
    }

    // MARK: - Sections

    /// Where a dragged section lands among the sections on the page.
    struct SectionDrop: Equatable, Sendable {
        /// The sections on the page in their new order.
        var order: [String]
        var indicator: CGRect
    }

    /// What dropping section `dragging` at `point` does, nil when it would
    /// change nothing. Over a section that shares its row with another one,
    /// the left half means before it and the right half after; over one
    /// that has its row, the top half means before and the bottom half
    /// after.
    static func sectionDrop(
        of dragging: String,
        at point: CGPoint,
        order: [String],
        frames: [String: CGRect],
        spacing: CGFloat
    ) -> SectionDrop? {
        func distance(_ frame: CGRect) -> CGFloat {
            let dx = max(frame.minX - point.x, 0, point.x - frame.maxX)
            let dy = max(frame.minY - point.y, 0, point.y - frame.maxY)
            return dx * dx + dy * dy
        }
        let placed = order.compactMap { id in frames[id].map { (id: id, frame: $0) } }
        guard order.contains(dragging),
              let target = placed.min(by: { distance($0.frame) < distance($1.frame) }),
              target.id != dragging else { return nil }

        let frame = target.frame
        let sharesRow = placed.contains { $0.id != target.id && abs($0.frame.minY - frame.minY) < 1 }
        let after = sharesRow ? point.x >= frame.midX : point.y >= frame.midY

        var next = order.filter { $0 != dragging }
        guard let index = next.firstIndex(of: target.id) else { return nil }
        next.insert(dragging, at: after ? index + 1 : index)
        guard next != order else { return nil }

        let indicator: CGRect
        if sharesRow {
            let x = after ? frame.maxX + spacing / 2 : frame.minX - spacing / 2
            indicator = CGRect(x: x - indicatorThickness / 2, y: frame.minY,
                               width: indicatorThickness, height: frame.height)
        } else {
            let y = after ? frame.maxY + spacing / 2 : frame.minY - spacing / 2
            indicator = CGRect(x: frame.minX, y: y - indicatorThickness / 2,
                               width: frame.width, height: indicatorThickness)
        }
        return SectionDrop(order: next, indicator: indicator)
    }
}
