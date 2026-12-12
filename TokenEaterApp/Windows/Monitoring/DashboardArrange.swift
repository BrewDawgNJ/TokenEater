import SwiftUI

// MARK: - Controller

/// The home page's arrange mode: whether it is on, what is being dragged,
/// and where every card and section sits, so a drag knows what it is over.
///
/// Owned by `MainAppView` and read by every `MonitoringView`, the page and
/// the embedded copy an added account draws through, so one drag state
/// serves them all. What it publishes changes when a drag starts and ends,
/// not while it moves: the pointer's position and the drop line live on
/// `feedback`, which only the ghost and the page's overlay observe.
@MainActor
final class DashboardArrangeController: ObservableObject {
    /// The coordinate space every frame and pointer position is in: the
    /// page's scrolling content, so a scroll moves nothing.
    static let space = "dashboardPage"

    struct CardRef: Equatable {
        var section: String
        var card: String
    }

    @Published var isArranging = false {
        didSet { if !isArranging { cancel() } }
    }
    /// The card under the pointer's drag, drawn faded where it was.
    @Published private(set) var draggingCard: CardRef?
    /// The section being dragged by its header.
    @Published private(set) var draggingSection: String?

    let feedback = DashboardDragFeedback()

    // Not published, deliberately: frames are written during layout, and a
    // published write there would ask for another layout.
    private var cardFrames: [String: [String: CGRect]] = [:]
    private var rowsFrames: [String: CGRect] = [:]
    private var sectionFrames: [String: CGRect] = [:]
    private var cardTarget: DashboardArrangement.Target?
    private var sectionOrder: [String]?

    func setCardFrame(_ frame: CGRect, section: String, card: String) {
        cardFrames[section, default: [:]][card] = frame
    }

    /// The frame of the stack that holds a section's rows.
    func setRowsFrame(_ frame: CGRect, section: String) {
        rowsFrames[section] = frame
    }

    func setSectionFrame(_ frame: CGRect, section: String) {
        sectionFrames[section] = frame
    }

    func cardFrame(_ ref: CardRef) -> CGRect? { cardFrames[ref.section]?[ref.card] }
    func rowsFrame(section: String) -> CGRect? { rowsFrames[section] }
    func sectionFrame(_ section: String) -> CGRect? { sectionFrames[section] }

    // MARK: Cards

    /// A tick of a card's drag. `rows` are the section's visible rows.
    func dragCard(_ ref: CardRef, rows: [[String]], location: CGPoint, translation: CGSize) {
        guard isArranging else { return }
        if draggingCard != ref { draggingCard = ref }
        feedback.translation = translation
        let frames = cardFrames[ref.section] ?? [:]
        let drop = DashboardArrangement.drop(
            of: ref.card,
            at: location,
            rows: rows,
            frames: frames,
            width: rowsFrames[ref.section]?.width ?? 0,
            spacing: DS.Spacing.sm
        )
        cardTarget = drop?.target
        feedback.setIndicator(drop?.indicator)
    }

    /// Ends a card's drag: where it landed, nil when it goes back.
    func endCardDrag() -> DashboardArrangement.Target? {
        let target = cardTarget
        cancel()
        return target
    }

    // MARK: Sections

    /// A tick of a section's drag. `order` are the sections on the page.
    func dragSection(_ id: String, order: [String], location: CGPoint, translation: CGSize) {
        guard isArranging else { return }
        if draggingSection != id { draggingSection = id }
        feedback.translation = translation
        let drop = DashboardArrangement.sectionDrop(
            of: id, at: location, order: order, frames: sectionFrames, spacing: DS.Spacing.md
        )
        sectionOrder = drop?.order
        feedback.setIndicator(drop?.indicator)
    }

    /// Ends a section's drag: the page's new order, nil when nothing moves.
    func endSectionDrag() -> [String]? {
        let order = sectionOrder
        cancel()
        return order
    }

    func cancel() {
        cardTarget = nil
        sectionOrder = nil
        if draggingCard != nil { draggingCard = nil }
        if draggingSection != nil { draggingSection = nil }
        feedback.translation = .zero
        feedback.setIndicator(nil)
    }
}

/// What changes on every tick of a drag: how far the pointer went, and the
/// line that shows where a drop would land.
@MainActor
final class DashboardDragFeedback: ObservableObject {
    @Published var translation: CGSize = .zero
    @Published private(set) var indicator: CGRect?

    func setIndicator(_ rect: CGRect?) {
        if indicator != rect { indicator = rect }
    }
}

// MARK: - Frames

/// Reports the frame of the view it sits behind, in the page's space, while
/// arrange mode is on. Nothing is measured outside it.
struct ArrangeFrameReader: View {
    let active: Bool
    let report: (CGRect) -> Void

    var body: some View {
        if active {
            GeometryReader { geo in
                let frame = geo.frame(in: .named(DashboardArrangeController.space))
                Color.clear
                    .onAppear { report(frame) }
                    .onChange(of: frame) { _, new in report(new) }
            }
        }
    }
}

// MARK: - Rows

/// A section's cards in the rows the user dragged them into.
///
/// A row of one card has the section's width. A row of several splits it
/// evenly, as long as every card keeps its minimum; a narrower section puts
/// fewer per line, down to one, the way the automatic grid gives way.
///
/// In arrange mode every card carries a dashed outline and a drag: onto a
/// row it becomes a sibling there, above or below a row it gets a row of its
/// own. The card being dragged is drawn a second time over the section,
/// following the pointer, and faded where it was.
struct DashboardArrangedRows<Card: View>: View {
    let section: String
    /// The visible rows.
    let rows: [[String]]
    @ObservedObject var arrange: DashboardArrangeController
    /// A drag that ended on a drop line.
    let move: (String, DashboardArrangement.Target) -> Void
    @ViewBuilder let card: (String) -> Card

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            // The top row's cards draw in their glance format, which
            // needs more room each.
            ForEach(Array(rows.enumerated()), id: \.element) { index, row in
                rowView(row, glance: index == 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ArrangeFrameReader(active: arrange.isArranging) {
                arrange.setRowsFrame($0, section: section)
            }
        }
        .overlay(alignment: .topLeading) { ghost }
        .animation(reduceMotion ? nil : DS.Motion.glide, value: rows)
    }

    @ViewBuilder
    private func rowView(_ row: [String], glance: Bool) -> some View {
        if row.count == 1 {
            slot(row[0])
        } else {
            ViewThatFits(in: .horizontal) {
                ForEach(Array((1...row.count).reversed()), id: \.self) { perLine in
                    let minimum = DashboardArrangement.minimumWidth(
                        of: row, perLine: perLine, spacing: DS.Spacing.sm, glance: glance
                    )
                    lines(row, perLine: perLine)
                        .frame(minWidth: minimum, idealWidth: minimum, maxWidth: .infinity)
                }
            }
        }
    }

    private func lines(_ row: [String], perLine: Int) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            ForEach(DashboardArrangement.lines(row, perLine: perLine), id: \.self) { line in
                EqualWidthRow(spacing: DS.Spacing.sm) {
                    ForEach(line, id: \.self) { id in
                        slot(id)
                    }
                }
            }
        }
    }

    private func slot(_ id: String) -> some View {
        let ref = DashboardArrangeController.CardRef(section: section, card: id)
        return ArrangeCardSlot(
            ref: ref,
            arrange: arrange,
            onChanged: { value in
                arrange.dragCard(ref, rows: rows, location: value.location, translation: value.translation)
            },
            onEnded: {
                if let target = arrange.endCardDrag() { move(id, target) }
            }
        ) {
            card(id)
        }
    }

    @ViewBuilder
    private var ghost: some View {
        if let ref = arrange.draggingCard, ref.section == section,
           let frame = arrange.cardFrame(ref),
           let origin = arrange.rowsFrame(section: section)?.origin {
            ArrangeGhost(
                feedback: arrange.feedback,
                size: frame.size,
                origin: CGPoint(x: frame.minX - origin.x, y: frame.minY - origin.y)
            ) {
                card(ref.card)
            }
        }
    }
}

/// One card of an arranged section. Outside arrange mode it is the card and
/// nothing else. In it, a dashed outline sits over the card and takes the
/// pointer: the card under it neither flips nor opens its menu, it drags.
private struct ArrangeCardSlot<Content: View>: View {
    let ref: DashboardArrangeController.CardRef
    @ObservedObject var arrange: DashboardArrangeController
    let onChanged: (DragGesture.Value) -> Void
    let onEnded: () -> Void
    @ViewBuilder let content: Content

    private var radius: CGFloat {
        switch DashboardCard.kind(of: ref.card) {
        case .hero: return DS.Radius.cardLg
        case .footer: return DS.Radius.input
        default: return DS.Radius.card
        }
    }

    var body: some View {
        let active = arrange.isArranging
        let lifted = arrange.draggingCard == ref
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(lifted ? 0.25 : 1)
            .overlay {
                if active {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(
                            DS.Palette.accentHistory.opacity(lifted ? 0.9 : 0.5),
                            style: StrokeStyle(lineWidth: 1, dash: [5, 4])
                        )
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(
                                minimumDistance: 3,
                                coordinateSpace: .named(DashboardArrangeController.space)
                            )
                            .onChanged(onChanged)
                            .onEnded { _ in onEnded() }
                        )
                        .help(String(localized: "tooltip.dashboard.arrange.card"))
                }
            }
            .background {
                ArrangeFrameReader(active: active) {
                    arrange.setCardFrame($0, section: ref.section, card: ref.card)
                }
            }
    }
}

/// The dragged card, drawn over its section at the size it had, following
/// the pointer. Only this view reads the pointer on every tick.
private struct ArrangeGhost<Content: View>: View {
    @ObservedObject var feedback: DashboardDragFeedback
    let size: CGSize
    let origin: CGPoint
    @ViewBuilder let content: Content

    var body: some View {
        content
            .frame(width: size.width, height: size.height, alignment: .top)
            .scaleEffect(1.02)
            // See-through enough that the drop line under it still reads.
            .opacity(0.88)
            .shadow(color: .black.opacity(0.5), radius: 16, y: 8)
            .offset(
                x: origin.x + feedback.translation.width,
                y: origin.y + feedback.translation.height
            )
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: - Section handle

/// A section's header in arrange mode: a grip in front of the name and a
/// drag over the whole header, which moves the section among the others.
struct ArrangeSectionHandle: ViewModifier {
    let id: String
    @ObservedObject var arrange: DashboardArrangeController
    let onChanged: (DragGesture.Value) -> Void
    let onEnded: () -> Void

    func body(content: Content) -> some View {
        let active = arrange.isArranging
        HStack(spacing: DS.Spacing.xs) {
            if active {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(DS.Palette.accentHistory)
            }
            content
        }
        .overlay {
            if active {
                RoundedRectangle(cornerRadius: DS.Radius.input, style: .continuous)
                    .strokeBorder(
                        DS.Palette.accentHistory.opacity(0.5),
                        style: StrokeStyle(lineWidth: 1, dash: [5, 4])
                    )
                    .padding(-4)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(
                            minimumDistance: 3,
                            coordinateSpace: .named(DashboardArrangeController.space)
                        )
                        .onChanged(onChanged)
                        .onEnded { _ in onEnded() }
                    )
                    .help(String(localized: "tooltip.dashboard.arrange.column"))
            }
        }
    }
}

// MARK: - Overlay

/// What a drag draws over the whole page: the line where a drop would land
/// and, for a section, its outline following the pointer.
struct DashboardArrangeOverlay: View {
    @ObservedObject var arrange: DashboardArrangeController
    @ObservedObject var feedback: DashboardDragFeedback

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if let id = arrange.draggingSection, let frame = arrange.sectionFrame(id) {
                RoundedRectangle(cornerRadius: DS.Radius.cardLg, style: .continuous)
                    .fill(DS.Palette.accentHistory.opacity(0.08))
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.cardLg, style: .continuous)
                            .strokeBorder(DS.Palette.accentHistory.opacity(0.7), lineWidth: 1)
                    )
                    .frame(width: frame.width, height: frame.height)
                    .offset(
                        x: frame.minX + feedback.translation.width,
                        y: frame.minY + feedback.translation.height
                    )
            }
            if let line = feedback.indicator {
                Capsule()
                    .fill(DS.Palette.accentHistory)
                    .frame(width: line.width, height: line.height)
                    .dsGlow(DS.Palette.accentHistory, radius: 5, opacity: 0.8)
                    .offset(x: line.minX, y: line.minY)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
