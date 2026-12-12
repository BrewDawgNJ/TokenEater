import SwiftUI

/// Stats space -> tile-based dashboard.
///
/// Layout follows the CleanMyMac X language : a prominent hero tile carrying
/// the dominant session metric, a grid of secondary metric tiles, a pacing
/// signal row, and an optional extra-usage card. Every surface uses
/// `dsGlass` and pulls colors from `DS` tokens for chrome, while the
/// gauge/pacing colors continue to flow from `ThemeStore` so user themes
/// (default / neon / pastel / monochrome) stay in control of the data hue.
struct MonitoringView: View {
    @EnvironmentObject private var codexStore: CodexUsageStore
    @EnvironmentObject private var museStore: MuseUsageStore
    @EnvironmentObject private var antigravityStore: AntigravityUsageStore
    private var windowStores: WindowProviderStores { WindowProviderStores(codex: codexStore, muse: museStore, antigravity: antigravityStore) }
    @EnvironmentObject private var usageStore: UsageStore
    @EnvironmentObject private var themeStore: ThemeStore
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var sessionStore: SessionStore
    @EnvironmentObject private var vendorStatusStore: VendorStatusStore
    @EnvironmentObject private var accountsStore: AccountsStore
    /// The page's arrange mode, shared with the embedded copies.
    @EnvironmentObject private var arrange: DashboardArrangeController

    /// Set when this view draws one added Claude account as a column of the
    /// All dashboard: only that account's notice and Claude blocks, over the
    /// account's own `UsageStore`, which the caller injects into the
    /// environment. No header and no scroll view, since the page around it
    /// has both.
    var embeddedAccount: AccountID? = nil
    /// Whether an embedded copy lays its pacing cards side by side, which a
    /// column does once it has the page's width to itself.
    var embeddedPacingAbreast: Bool = false

    /// Lightweight 7d daily-buckets store for the back-of-card stats.
    /// Loaded once on appear, refreshed if older than 60s. The main
    /// account's is owned by `MainAppView` so the cache survives navigation
    /// between spaces; an added account's lives on its `AccountRuntime`, and
    /// reads that account's own folder.
    @ObservedObject var insightsStore: MonitoringInsightsStore

    @State private var lastUpdateText = ""
    @State private var heroHover = false
    @State private var refreshHovering = false
    @State private var arrangeHovering = false
    // Hero flip state lives at the parent because `heroTile` is a
    // computed var (not its own struct).
    @State private var heroFlipped: Bool = false
    @State private var heroBlurProgress: CGFloat = 0
    @State private var heroFlipping: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.glowIntensity) private var glowIntensity
    /// Whether the page put a header over this embedded copy's section.
    @Environment(\.dashboardColumnHeaded) private var embeddedHeaded

    var body: some View {
        if embeddedAccount != nil {
            VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                ProviderStatusNotice(provider: .claude)
                if let embeddedAccount {
                    sectionCards(for: .claude(embeddedAccount), pacingAbreast: embeddedPacingAbreast,
                                 headed: embeddedHeaded)
                }
            }
            .onAppear { insightsStore.warmIfStale() }
        } else {
            page
        }
    }

    private var page: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: DS.Spacing.md) {
                header
                if arrange.isArranging {
                    arrangeHint
                }

                // One ordered list of blocks drives all three modes. A
                // provider mode renders it once; All renders it once per
                // section, each section a stack of its own, laid out as
                // Studio's Layout and Section order say.
                if isComparing {
                    comparison
                } else if let column = columns.first {
                    VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                        ProviderStatusNotice(provider: column.provider)
                        sectionCards(for: column, pacingAbreast: true, headed: false)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.glanceCard)
                }
                CodexInvitationRow()
            }
            // The whole block changes shape on a mode switch, not just the
            // band it used to live on, so the animation moved up with it. One
            // value drives it, and `glide` has no overshoot because these
            // cards are expensive to rasterise at a new size.
            .animation(reduceMotion ? nil : DS.Motion.glide, value: columns)
            // What a drag draws over the page, in the space the cards report
            // their frames in: both sit on the content, inside its padding.
            .overlay(alignment: .topLeading) {
                DashboardArrangeOverlay(arrange: arrange, feedback: arrange.feedback)
            }
            .coordinateSpace(name: DashboardArrangeController.space)
            .padding(DS.Spacing.md)
        }
        // Arrange mode belongs to a visit of the page.
        .onDisappear { arrange.isArranging = false }
        .task {
            refreshLastUpdateText()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                refreshLastUpdateText()
            }
        }
        .onAppear { insightsStore.warmIfStale() }
        // Claude mode moving to another account hands this page that
        // account's insights; the view stays, so appear does not fire again.
        .onChange(of: ObjectIdentifier(insightsStore)) { _, _ in insightsStore.warmIfStale() }
        .onChange(of: usageStore.lastUpdate) { _, _ in refreshLastUpdateText() }
    }

    /// Maps a tile id to the matching `ModelFamily` (nil = all-models).
    /// `cowork` maps to nil because it's not present in the JSONL stream
    /// that `SessionHistoryService` aggregates - it falls back to the
    /// minimal back-of-card content.
    private func tileFamily(for id: String) -> ModelFamily? {
        switch id {
        case "sonnet": return .sonnet
        case "opus":   return .opus
        case "weekly": return nil
        default:       return nil
        }
    }

    /// True only for tiles whose family is represented in the JSONL data
    /// (weekly, sonnet, opus). Cowork gets the simple back.
    private func hasRichBack(tileId: String) -> Bool {
        ["weekly", "sonnet", "opus"].contains(tileId)
    }

    // MARK: - Glance window

    /// Which Claude window the glance card shows. Automatic means the shortest
    /// window the plan actually has: the 5-hour one, the window that blocks
    /// you in the next ten minutes, or the week on a plan without it (Claude
    /// Ultra). The same rule drives the Codex card, which is what stops the
    /// two cards from quietly answering different questions.
    enum ClaudeHeroWindow: String, CaseIterable {
        case session
        case weekly

        /// Literal keys rather than an interpolated one: a dynamic key is not
        /// a `LocalizationValue`, and it also hides the string from every tool
        /// that extracts them.
        var localizedLabel: String {
            switch self {
            case .session: return String(localized: "dashboard.hero.window.session")
            case .weekly:  return String(localized: "dashboard.hero.window.weekly")
            }
        }
        var duration: TimeInterval { self == .session ? 5 * 3600 : 7 * 86_400 }

        /// The window drawn for a stored choice (nil is automatic). Without
        /// a session window the week is drawn whatever was chosen, and the
        /// choice is kept as it is: the day the window comes back (Ultra to
        /// Max), the card shows what the user picked.
        static func resolve(pinned: String?, hasSessionWindow: Bool) -> ClaudeHeroWindow {
            guard hasSessionWindow else { return .weekly }
            return pinned.flatMap(ClaudeHeroWindow.init(rawValue:)) ?? .session
        }
    }

    /// The account whose glance card this view draws: the embedded one, the
    /// one Claude mode is focused on, or the main account.
    private var heroAccount: AccountID {
        if let embeddedAccount { return embeddedAccount }
        return settingsStore.activeProviderMode == .claude ? settingsStore.focusedClaudeAccount : .main
    }

    var claudeHeroWindow: ClaudeHeroWindow {
        ClaudeHeroWindow.resolve(
            pinned: settingsStore.heroWindow(for: .claude, account: heroAccount),
            hasSessionWindow: usageStore.hasSessionWindow
        )
    }

    /// The window picker lives in a context menu rather than on the card.
    /// The card is a Button that flips on click, and a menu nested in a
    /// Button's label does not reliably receive its own clicks; right-click is
    /// the macOS gesture for "what else can this do" anyway.
    /// `unavailable` maps an option the plan does not have to the reason,
    /// shown beside it on a disabled line; a stored choice of such an option
    /// draws as automatic, so the checkmark goes there.
    @ViewBuilder
    private func heroWindowMenu(
        for provider: MetricProvider,
        options: [(id: String, label: String)],
        unavailable: [String: String] = [:]
    ) -> some View {
        Section(String(localized: "dashboard.hero.window.menu")) {
            let account = provider == .claude ? heroAccount : .main
            let stored = settingsStore.heroWindow(for: provider, account: account)
            let effective = stored.flatMap { unavailable[$0] == nil ? $0 : nil }
            Button {
                settingsStore.setHeroWindow(nil, for: provider, account: account)
            } label: {
                Label(String(localized: "dashboard.hero.window.auto"),
                      systemImage: effective == nil ? "checkmark" : "")
            }
            ForEach(options, id: \.id) { option in
                let reason = unavailable[option.id]
                Button {
                    settingsStore.setHeroWindow(option.id, for: provider, account: account)
                } label: {
                    Label(reason.map { "\(option.label) (\($0))" } ?? option.label,
                          systemImage: effective == option.id ? "checkmark" : "")
                }
                .disabled(reason != nil)
            }
        }
    }

    // MARK: - Glance band

    /// The providers this page is rendering right now, in declaration order.
    /// Everything that used to ask "Claude and/or Codex?" asks this instead,
    /// so adding a third provider changes `activeProviders` and nothing here.
    var visibleProviders: [MetricProvider] {
        settingsStore.activeProviders.filter { settingsStore.activeProviderMode.shows($0) }
    }

    var showsClaude: Bool { visibleProviders.contains(.claude) }

    var showsCodex: Bool { visibleProviders.contains(.codex) }

    var showsMuse: Bool { visibleProviders.contains(.muse) }
    var showsAntigravity: Bool { visibleProviders.contains(.antigravity) }

    /// The page's sections: in All, every running Claude account and Codex
    /// in the section order of Studio; in a provider mode, the one it shows.
    private var columns: [HomeSection] {
        MonitoringColumns.columns(
            mode: settingsStore.activeProviderMode,
            focused: settingsStore.focusedClaudeAccount,
            sections: settingsStore.runningSections
        )
    }

    /// True when the page has two sections or more. A provider mode, or a
    /// single active provider with a single account, gets that provider's
    /// own full page instead, with nothing to tell apart. An embedded
    /// account section is always part of several.
    private var isComparing: Bool {
        embeddedAccount != nil || columns.count > 1
    }

    /// The sections All shows. An added account whose store is not there
    /// yet (just added, or resumed) is left out rather than drawn empty.
    private var comparisonColumns: [HomeSection] {
        columns.filter { column in
            guard case .claude(let account) = column, !account.isMain else { return true }
            return accountsStore.usageStore(for: account) != nil
        }
    }

    /// All's sections, laid out as Studio's Arrangement asks (see
    /// `MonitoringColumns.candidates`): as many per row as the layout asks
    /// for and the width allows, widest first, down to stacked full width.
    ///
    /// The width decides through `ViewThatFits`, not a measured `@State`:
    /// nothing to store on every frame of a resize, nothing stale after a
    /// mode switch, and the first frame is already the right layout.
    @ViewBuilder
    private var comparison: some View {
        let shown = comparisonColumns
        let candidates = MonitoringColumns.candidates(layout: settingsStore.homeLayout, sections: shown.count)
        if candidates.count > 1 {
            ViewThatFits(in: .horizontal) {
                ForEach(candidates, id: \.self) { perRow in
                    let minimum = MonitoringColumns.abreastMinimumWidth(perRow: perRow, spacing: DS.Spacing.md)
                    sectionRows(shown, perRow: perRow)
                        .frame(minWidth: minimum, idealWidth: minimum, maxWidth: .infinity)
                }
            }
        } else {
            sectionRows(shown, perRow: 1)
        }
    }

    private func sectionRows(_ sections: [HomeSection], perRow: Int) -> some View {
        let sideBySide = perRow > 1
        // A header names every section once two Claude accounts share the
        // page, and whenever the sections stack, where a section's cards
        // would otherwise run into the next one's with only a name in front
        // of some labels to tell them apart. Claude and Codex side by side
        // keep 6.0's look: no header, the provider's name in front of each
        // card's label.
        // Three or more abreast always get headers: the columns are too
        // narrow for the name in front of every label.
        // Arrange mode heads every section too: the header is what a
        // section is dragged by.
        let headed = settingsStore.showsAccountMarkers || !sideBySide || perRow > 2 || arrange.isArranging
        // The section a card is being dragged in draws over its neighbours,
        // so the card is never cut by the next column.
        let lifted = arrange.draggingCard?.section
        // Rows sit further apart than cards, so a section reads as a unit
        // and the next header starts a new one.
        return VStack(alignment: .leading, spacing: DS.Spacing.xl) {
            ForEach(MonitoringColumns.rows(sections, perRow: perRow), id: \.self) { row in
                // Each section is its own top-aligned stack, at one shared
                // width. A last row with one section left keeps the width of
                // the ones above, so its cards never spread to the full page.
                // The next row starts under the taller section.
                EqualWidthRow(spacing: DS.Spacing.md) {
                    ForEach(row) { section in
                        sectionView(section, pacingAbreast: !sideBySide, headed: headed)
                    }
                    if row.count < perRow {
                        Color.clear.frame(height: 0)
                    }
                }
                .zIndex(row.contains { $0.storageID == lifted } ? 1 : 0)
            }
        }
        // Two small cards per row at most in a section that shares its row,
        // three where it has the page (and only when three fit).
        .environment(\.dashboardTilesPerRow, MetricsGridLayout.maxPerRow(sideBySide: sideBySide))
        // Under a header the cards drop the name in front of their labels.
        .environment(\.dashboardColumnHeaded, headed)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// One section, top to bottom: its header, its notice, then its blocks.
    /// The main account and Codex draw here as they always have; an added
    /// account draws through an embedded copy of this view over its own
    /// `UsageStore`.
    private func sectionView(_ section: HomeSection, pacingAbreast: Bool, headed: Bool) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            if headed {
                columnHeader(section)
                    .modifier(sectionHandle(section))
            }
            switch section {
            case .claude(let account) where !account.isMain:
                if let store = accountsStore.usageStore(for: account) {
                    MonitoringView(
                        embeddedAccount: account,
                        embeddedPacingAbreast: pacingAbreast,
                        insightsStore: accountsStore.insightsStore(for: account) ?? insightsStore
                    )
                        .environmentObject(store)
                }
            default:
                ProviderStatusNotice(provider: section.provider)
                sectionCards(for: section, pacingAbreast: pacingAbreast, headed: headed)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .opacity(arrange.draggingSection == section.storageID ? 0.35 : 1)
        .background {
            ArrangeFrameReader(active: arrange.isArranging) {
                arrange.setSectionFrame($0, section: section.storageID)
            }
        }
        .zIndex(arrange.draggingCard?.section == section.storageID ? 1 : 0)
        .transition(.glanceCard)
    }

    /// The drag a section's header carries in arrange mode: it moves the
    /// section among the ones on the page, and writes the same section
    /// order Studio does.
    private func sectionHandle(_ section: HomeSection) -> ArrangeSectionHandle {
        ArrangeSectionHandle(
            id: section.storageID,
            arrange: arrange,
            onChanged: { value in
                arrange.dragSection(
                    section.storageID,
                    order: comparisonColumns.map(\.storageID),
                    location: value.location,
                    translation: value.translation
                )
            },
            onEnded: {
                guard let order = arrange.endSectionDrag() else { return }
                settingsStore.setSectionOrder(order.compactMap(HomeSection.init(storageID:)))
            }
        )
    }

    /// What a section is: the account's identity dot and full name over a
    /// Claude section once several accounts share the page, the provider's
    /// mark and name otherwise ("Claude", or "Codex" as on its mode pill, or
    /// the name the user gave it). The dot only names the account; the values
    /// keep their risk colours. The section's plan sits at the far end, which
    /// is why a headed section's footer leaves its tier pill out.
    private func columnHeader(_ column: HomeSection) -> some View {
        HStack(spacing: DS.Spacing.xs) {
            columnTitle(column)
            Spacer(minLength: DS.Spacing.xs)
            columnPlan(column)
                .fixedSize()
                .layoutPriority(1)
        }
    }

    @ViewBuilder
    private func columnTitle(_ column: HomeSection) -> some View {
        switch column {
        case .claude(let account):
            if settingsStore.showsAccountMarkers {
                let summary = settingsStore.claudeAccount(account)
                DashboardColumnHeader(
                    accountName: summary?.name ?? MetricProvider.claude.displayName,
                    colorHex: summary?.colorHex ?? AccountPalette.presets[0]
                )
            } else {
                DashboardColumnHeader(title: ProviderMode.claude.localizedLabel) {
                    ProviderGlyph(provider: .claude, size: 11)
                        .foregroundStyle(DS.Palette.textTertiary)
                }
            }
        case .codex, .muse, .antigravity:
            let identity = settingsStore.providerIdentities
            let name = identity.name(for: column.provider)
            DashboardColumnHeader(title: name, hoverText: name) {
                HStack(spacing: 5) {
                    ProviderGlyph(provider: column.provider, size: 11)
                        .foregroundStyle(DS.Palette.textTertiary)
                    if let hex = identity.colorHex(for: column.provider) {
                        AccountDot(colorHex: hex, size: 9)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func columnPlan(_ column: HomeSection) -> some View {
        switch column {
        case .claude(let account):
            if let store = account.isMain ? usageStore : accountsStore.usageStore(for: account) {
                ClaudeColumnPlan(store: store)
            }
        case .codex:
            if codexStore.planType != .unknown {
                DashboardPlanBadge(plan: codexStore.planType.displayLabel, tint: codexStore.planType.badgeColor)
            }
        case .muse:
            if let plan = museStore.planLabel {
                DashboardPlanBadge(plan: plan, tint: MuseUsageStore.badgeTint)
            }
        case .antigravity:
            if let plan = antigravityStore.planLabel {
                DashboardPlanBadge(plan: plan, tint: AntigravityUsageStore.badgeTint)
            }
        }
    }

    /// A Claude account's tier as its footer pill words it: the rate-limit
    /// tier ("Max 5x"), or "Ultra", whose tier is Max 20x's.
    static func claudeTier(of store: UsageStore) -> String? {
        guard let tier = store.rateLimitTier else { return nil }
        return store.planType == .ultra ? "Ultra" : tier.formattedRateLimitTier
    }


    /// A section's cards: Studio's blocks, top to bottom, until the section
    /// is arranged on the page; from then on, and in arrange mode, each card
    /// on its own in the rows it was dragged into.
    @ViewBuilder
    private func sectionCards(for section: HomeSection, pacingAbreast: Bool, headed: Bool) -> some View {
        let provider = section.provider
        // A section that shares the page and the same one alone on it are
        // two shapes, so two arrangements.
        let solo = !isComparing
        let stored = settingsStore.dashboardArrangement(for: section, solo: solo)
        if arrange.isArranging || stored != nil {
            let automatic = DashboardArrangement.automaticRows(
                blocks: settingsStore.dashboardComposition.visibleBlocks
                    .filter { $0.providers.contains(provider) }
                    .map { (block: $0, cards: cardIDs(of: $0, for: provider, headed: headed)) },
                tilesPerRow: MetricsGridLayout.maxPerRow(sideBySide: !pacingAbreast),
                pacingAbreast: pacingAbreast
            )
            let full = DashboardArrangement.fullRows(stored: stored, automatic: automatic)
            let rows = DashboardArrangement.visibleRows(full, available: Set(automatic.joined()))
            // The top row is drawn large and the rest small, whichever card
            // sits where.
            let glance = DashboardArrangement.glanceCards(in: rows)
            DashboardArrangedRows(
                section: section.storageID,
                rows: rows,
                arrange: arrange,
                move: { card, target in
                    settingsStore.setDashboardArrangement(
                        DashboardArrangement.moving(card, to: target, in: full),
                        for: section,
                        solo: solo
                    )
                }
            ) { id in
                cardView(id, for: provider, glance: glance.contains(id))
            }
        } else {
            blocks(for: provider, pacingAbreast: pacingAbreast)
        }
    }

    /// The cards a block holds for this provider right now, as an
    /// arrangement names them. The same conditions as `blockContent`: a
    /// card that would not draw is not listed.
    private func cardIDs(of block: DashboardBlock, for provider: MetricProvider, headed: Bool) -> [String] {
        switch (block, provider) {
        case (.hero, _):
            return [DashboardCard.hero]
        case (.windows, .claude):
            return claudeGridTiles.map { DashboardCard.tile($0.id) }
        case (.windows, _):
            guard let store = windowStores.store(for: provider) else { return [] }
            return gridWindows(of: store).map { DashboardCard.tile(windowCardID($0, in: store)) }
        case (.pacing, .claude):
            return claudePaces.map { DashboardCard.pacing($0.id) }
        case (.pacing, _):
            guard let store = windowStores.store(for: provider) else { return [] }
            return pacingWindows(of: store).map { DashboardCard.pacing(windowCardID($0, in: store)) }
        case (.extraCredits, .claude):
            return usageStore.extraUsage?.isEnabled == true ? [DashboardCard.extraCredits] : []
        case (.extraCredits, _):
            return []
        case (.footer, _):
            // A footer with no pill to show is nothing to drag: under a
            // header its tier pill is the header's.
            return footerHasPills(for: provider, headed: headed) ? [DashboardCard.footer] : []
        }
    }

    private func footerHasPills(for provider: MetricProvider, headed: Bool) -> Bool {
        let pills: [DashboardPill]
        switch provider {
        case .claude: pills = claudePills
        case .codex: pills = CodexFooterPills.pills(of: codexStore)
        case .muse: pills = MuseFooterPills.pills(of: museStore)
        case .antigravity: pills = AntigravityFooterPills.pills(of: antigravityStore)
        }
        return !DashboardPillRow.shown(pills, headed: headed).isEmpty
    }

    /// One card of an arranged section, in the format its row asks for:
    /// `glance` in the top row (the number at full size beside a ring, on
    /// the tall card), the small format anywhere else. So the glance card
    /// moved down draws as a small card of its window, and a small card or
    /// a pacing card moved to the top draws like a glance card.
    @ViewBuilder
    private func cardView(_ id: String, for provider: MetricProvider, glance: Bool) -> some View {
        switch DashboardCard.kind(of: id) {
        case .hero:
            if glance {
                blockContent(.hero, for: provider, pacingAbreast: true)
            } else {
                heroAsSmallCard(for: provider)
            }
        case .tile(let tile):
            if provider == .claude {
                if let descriptor = claudeGridCards.first(where: { $0.id == tile }) {
                    if glance {
                        GlanceTileCard(
                            tile: descriptor,
                            provider: .claude,
                            zone: tile == "weekly" ? usageStore.pacingResult?.zone : nil,
                            name: accountName
                        )
                    } else {
                        metricTile(descriptor)
                    }
                }
            } else if let store = windowStores.store(for: provider),
                      let window = gridWindows(of: store).first(where: { windowCardID($0, in: store) == tile }) {
                if glance {
                    windowGlance(window, for: provider)
                } else {
                    metricTile(windowTile(window, for: provider))
                }
            }
        case .pacing(let pace):
            if provider == .claude {
                if let card = claudePaces.first(where: { $0.id == pace }) {
                    if glance {
                        GlancePacingCard(
                            provider: .claude,
                            pacing: card.pacing,
                            label: card.label,
                            caption: card.cooldown ? cooldownCaption(for: card.pacing) : nil,
                            name: accountName
                        )
                    } else {
                        claudePaceCard(card)
                    }
                }
            } else if let store = windowStores.store(for: provider),
                      let window = pacingWindows(of: store).first(where: { windowCardID($0, in: store) == pace }),
                      let pacing = window.pacing {
                if glance {
                    GlancePacingCard(
                        provider: provider,
                        pacing: pacing,
                        label: codexPacingLabel(window),
                        name: settingsStore.providerIdentities.customName(provider)
                    )
                } else {
                    windowPaceCard(window, for: provider)
                }
            }
        case .extraCredits:
            blockContent(.extraCredits, for: provider, pacingAbreast: true)
        case .footer:
            blockContent(.footer, for: provider, pacingAbreast: true)
        case .none:
            EmptyView()
        }
    }

    /// The glance card's window as a small card, for a glance card an
    /// arrangement moved out of the top row. A glance card with no window
    /// to shrink (Muse's activity card) stays as it is.
    @ViewBuilder
    private func heroAsSmallCard(for provider: MetricProvider) -> some View {
        if provider == .claude {
            metricTile(claudeCard(claudeHeroDescriptor))
        } else if let store = windowStores.store(for: provider),
                  let hero = WindowHeroCard<CodexUsageStore>.heroWindow(
                      of: store, pinned: settingsStore.heroWindow(for: provider)
                  ) {
            metricTile(windowTile(hero, for: provider))
        } else {
            blockContent(.hero, for: provider, pacingAbreast: true)
        }
    }

    /// The window Claude's glance card shows, as a small card describes
    /// one. The 5-hour window has no small card of its own otherwise.
    private var claudeHeroDescriptor: TileDescriptor {
        if claudeHeroWindow == .weekly, let weekly = secondaryTiles.first(where: { $0.id == "weekly" }) {
            return weekly
        }
        return TileDescriptor(
            id: "session",
            label: String(localized: "dashboard.hero.window.session"),
            icon: "timer",
            pct: usageStore.fiveHourPct,
            resetText: usageStore.fiveHourReset.isEmpty ? nil : usageStore.fiveHourReset,
            resetDate: usageStore.lastUsage?.fiveHour?.resetsAtDate,
            windowDuration: ClaudeHeroWindow.session.duration
        )
    }

    /// A window provider's window in the glance format.
    @ViewBuilder
    private func windowGlance(_ window: RateWindowSnapshot, for provider: MetricProvider) -> some View {
        switch provider {
        case .codex: WindowHeroCard(store: codexStore, showing: window.id)
        case .muse: WindowHeroCard(store: museStore, showing: window.id)
        case .antigravity: WindowHeroCard(store: antigravityStore, showing: window.id)
        case .claude: EmptyView()
        }
    }

    /// The name an arrangement gives a window provider's window: its kind
    /// ("session", "weekly"), which holds when a backend nudges the
    /// duration, unless two windows share it.
    private func windowCardID(_ window: RateWindowSnapshot, in store: any WindowedUsageStore) -> String {
        store.windows.filter { $0.kind == window.kind }.count == 1 ? window.kind.rawValue : window.id
    }

    /// Renders one provider's blocks, in the order Studio put them.
    @ViewBuilder
    private func blocks(for provider: MetricProvider, pacingAbreast: Bool) -> some View {
        ForEach(settingsStore.dashboardComposition.visibleBlocks) { block in
            if block.providers.contains(provider) {
                blockContent(block, for: provider, pacingAbreast: pacingAbreast)
            }
        }
    }

    @ViewBuilder
    private func blockContent(_ block: DashboardBlock, for provider: MetricProvider, pacingAbreast: Bool) -> some View {
        switch (block, provider) {
        case (.hero, .claude):
            heroTile
                .contextMenu {
                    heroWindowMenu(
                        for: .claude,
                        options: ClaudeHeroWindow.allCases.map { (id: $0.rawValue, label: $0.localizedLabel) },
                        unavailable: usageStore.hasSessionWindow ? [:] : [
                            ClaudeHeroWindow.session.rawValue: EditorUnavailability.noSessionWindow(
                                EditorUnavailability.planName(of: usageStore)
                            ).label,
                        ]
                    )
                }
        case (.hero, .codex):
            windowHero(WindowHeroCard(store: codexStore), store: codexStore)
        case (.hero, .muse):
            // An answer with no window at all (no allowance sent, or nothing
            // to track) has no percentage: show Muse's own token counts.
            if museStore.windows.isEmpty, museStore.emptyReason != nil, museStore.errorState == .none {
                MuseActivityCard(activity: museStore.localActivity)
            } else {
                windowHero(WindowHeroCard(store: museStore), store: museStore)
            }

        case (.hero, .antigravity):
            windowHero(WindowHeroCard(store: antigravityStore), store: antigravityStore)

        case (.windows, .claude):
            // The hero already shows one window, so the grid never repeats it.
            // On a plan with only the week and no per-model limit that leaves
            // nothing, and an empty grid would only add a gap.
            if !claudeGridTiles.isEmpty {
                grid(of: claudeGridCards)
            }
        case (.windows, .codex), (.windows, .muse), (.windows, .antigravity):
            // Same rule as Claude's: a plan whose only window is the one the
            // hero shows leaves the grid empty, and an empty grid still takes
            // a slot in the section's stack, doubling the gap under the hero.
            if let store = windowStores.store(for: provider), !gridWindows(of: store).isEmpty {
                grid(of: gridWindows(of: store).map { windowTile($0, for: provider) })
            }

        case (.pacing, .claude):
            claudePacing(abreast: pacingAbreast)
        case (.pacing, .codex), (.pacing, .muse), (.pacing, .antigravity):
            if let store = windowStores.store(for: provider) {
                windowPacing(store, abreast: pacingAbreast)
            }

        case (.extraCredits, .claude):
            if let extra = usageStore.extraUsage, extra.isEnabled {
                extraUsageTile(extra)
            }
        case (.extraCredits, .codex), (.extraCredits, .muse), (.extraCredits, .antigravity):
            EmptyView()

        case (.footer, .claude):
            footerPills
        case (.footer, .codex):
            CodexFooterPills()
        case (.footer, .muse):
            MuseFooterPills()
        case (.footer, .antigravity):
            AntigravityFooterPills()
        }
    }

    /// Side by side when the column has the page's width (a single-provider
    /// page, or a column stacked alone on its row), one under the other in a
    /// column that shares the page: the pacing row has always been two cards
    /// abreast where there was room for it.
    @ViewBuilder
    private func claudePacing(abreast: Bool) -> some View {
        let cards = claudePaces
        if cards.isEmpty {
            EmptyView()
        } else if abreast {
            HStack(spacing: DS.Spacing.sm) {
                ForEach(cards) { card in
                    claudePaceCard(card)
                        .frame(maxWidth: .infinity)
                }
            }
        } else {
            VStack(spacing: DS.Spacing.sm) {
                ForEach(cards) { card in
                    claudePaceCard(card)
                }
            }
        }
    }

    /// One of Claude's pacing cards, as the block and an arrangement both
    /// draw it.
    private struct ClaudePace: Identifiable {
        let id: String
        let pacing: PacingResult
        let label: String
        let shortLabel: String
        let icon: String
        let workweek: Bool
        let cooldown: Bool
    }

    /// Claude's pacing cards, shortest window first. None while the numbers
    /// are frozen: a pace measures them against a clock that kept running,
    /// meaningless once the login stopped answering. No session card on a
    /// plan without the window (it has no pace).
    private var claudePaces: [ClaudePace] {
        guard usageStore.lastNumbersDate == nil, !usageStore.hasNoNumbers else { return [] }
        return [
            (usageStore.hasSessionWindow ? usageStore.fiveHourPacing : nil).map {
                ClaudePace(id: "session", pacing: $0,
                           label: String(localized: "pacing.session.label"),
                           shortLabel: String(localized: "pacing.session.label.short"),
                           icon: "clock.fill", workweek: false, cooldown: false)
            },
            usageStore.pacingResult.map {
                ClaudePace(id: "weekly", pacing: $0,
                           label: String(localized: "pacing.weekly.label"),
                           shortLabel: String(localized: "pacing.weekly.label.short"),
                           icon: "calendar.badge.clock", workweek: true, cooldown: true)
            },
        ].compactMap { $0 }
    }

    private func claudePaceCard(_ pace: ClaudePace) -> some View {
        pacingCard(pacing: pace.pacing, label: pace.label, shortLabel: pace.shortLabel,
                   prefix: labelPrefix(for: .claude), icon: pace.icon,
                   showWorkweekBadge: pace.workweek, showCooldown: pace.cooldown)
    }

    /// A window-based provider's glance card, with its window picker.
    private func windowHero(_ card: some View, store: any WindowedUsageStore) -> some View {
        card.contextMenu {
            heroWindowMenu(for: store.provider, options: store.windows
                .sorted { $0.windowDuration < $1.windowDuration }
                .map { (id: $0.kind.rawValue, label: $0.kind.heroLabel(for: $0.windowDuration)) })
        }
    }

    @ViewBuilder
    private func windowPacing(_ store: any WindowedUsageStore, abreast: Bool) -> some View {
        let provider = store.provider
        let windows = pacingWindows(of: store)
        if abreast {
            HStack(spacing: DS.Spacing.sm) {
                ForEach(windows) { window in
                    windowPaceCard(window, for: provider)
                        .frame(maxWidth: .infinity)
                }
            }
        } else {
            VStack(spacing: DS.Spacing.sm) {
                ForEach(windows) { window in
                    windowPaceCard(window, for: provider)
                }
            }
        }
    }

    /// A window provider's windows that have a pace, shortest first.
    private func pacingWindows(of store: any WindowedUsageStore) -> [RateWindowSnapshot] {
        store.windows
            .sorted { $0.windowDuration < $1.windowDuration }
            .filter { $0.pacing != nil }
    }

    @ViewBuilder
    private func windowPaceCard(_ window: RateWindowSnapshot, for provider: MetricProvider) -> some View {
        if let pacing = window.pacing {
            CodexPacingCard(
                pacing: pacing,
                windowLabel: codexPacingLabel(window),
                shortLabel: window.kind.heroLabel(for: window.windowDuration),
                isSession: window.kind == .session,
                labelPrefix: labelPrefix(for: provider)
            )
        }
    }

    /// "Session pacing", "Weekly pacing", like Claude's cards. The bare
    /// window name read exactly like the window's own tile once no provider
    /// prefix stood in front of it (a headed column, Codex mode).
    private func codexPacingLabel(_ window: RateWindowSnapshot) -> String {
        switch window.kind {
        case .session: return String(localized: "pacing.session.label")
        case .weekly: return String(localized: "pacing.weekly.label")
        case .other:
            return window.kind.heroLabel(for: window.windowDuration) + " · " + String(localized: "pacing.label")
        }
    }

    /// Which tile the Claude hero is already showing, so the grid can skip it.
    /// Nil when the hero shows the 5-hour window, which has no tile of its own
    /// in the grid, so nothing is filtered out.
    private var claudeHeroTileID: String? {
        claudeHeroWindow == .weekly ? "weekly" : nil
    }

    /// The small cards of a Claude column: every window but the one its hero
    /// already shows. In every mode: the duplicate showed up as soon as the
    /// hero was pinned to Weekly, which a Claude-only user can do as well.
    private var claudeGridTiles: [TileDescriptor] {
        secondaryTiles.filter { $0.id != claudeHeroTileID }
    }

    /// Claude's small cards as they are drawn: named for their column, and
    /// greyed while the login no longer answers.
    private var claudeGridCards: [TileDescriptor] {
        claudeGridTiles.map(claudeCard)
    }

    /// One of Claude's small cards as it is drawn.
    private func claudeCard(_ tile: TileDescriptor) -> TileDescriptor {
        var copy = labelled(tile, for: .claude)
        copy.lastNumbersDate = usageStore.lastNumbersDate
        copy.hasNumbers = !usageStore.hasNoNumbers
        // Frozen numbers make no claim about now.
        copy.limitReached = tile.pct >= 100
            && usageStore.lastNumbersDate == nil && !usageStore.hasNoNumbers
        return copy
    }

    /// A window-based provider's small card.
    private func windowTile(_ window: RateWindowSnapshot, for provider: MetricProvider) -> TileDescriptor {
        let marked: Set<String> = windowStores.store(for: provider).map { store in
            RateWindowSnapshot.limitMarked(
                windows: store.windows,
                hero: WindowHeroCard<CodexUsageStore>.heroWindow(
                    of: store, pinned: settingsStore.heroWindow(for: provider)
                ),
                limitReached: store.limitReached
            )
        } ?? []
        return labelled(TileDescriptor(
            id: provider.rawValue + "-" + window.id,
            label: window.kind.heroLabel(for: window.windowDuration),
            icon: window.kind == .session ? "timer" : "calendar",
            pct: window.pct,
            resetText: window.relativeReset,
            resetDate: window.resetDate,
            windowDuration: window.windowDuration,
            limitReached: marked.contains(window.id)
        ), for: provider)
    }

    /// A window-based provider's small cards: every window but the hero's.
    private func gridWindows(of store: any WindowedUsageStore) -> [RateWindowSnapshot] {
        let hero = WindowHeroCard<CodexUsageStore>.heroWindow(
            of: store, pinned: settingsStore.heroWindow(for: store.provider)
        )
        return store.windows
            .sorted { $0.windowDuration < $1.windowDuration }
            .filter { $0.id != hero?.id }
    }

    /// The name a card label starts with while several sections share the
    /// page: the provider's, as in 6.0, or the account's. The card drops it
    /// when a header above the section already names it
    /// (`dashboardColumnHeaded`, which the page sets per arrangement): "WORK ·
    /// WEEKLY" under "Work" only costs the label its room.
    private func labelPrefix(for provider: MetricProvider) -> String? {
        isComparing ? columnName(for: provider) : nil
    }

    /// The name a card label gives its column: the provider, or once two
    /// Claude accounts run, the account's own name, since every Claude
    /// column draws with Claude's provider.
    private func columnName(for provider: MetricProvider) -> String {
        guard provider == .claude else { return settingsStore.providerIdentities.label(for: provider) }
        return accountName ?? provider.displayName
    }

    /// The name of the account this view draws, once there are several to
    /// tell apart.
    private var accountName: String? {
        guard settingsStore.showsAccountMarkers else { return nil }
        return settingsStore.claudeAccount(heroAccount)?.name
    }

    /// A tile keeps the name apart, so it can drop it when it runs short.
    private func labelled(_ tile: TileDescriptor, for provider: MetricProvider) -> TileDescriptor {
        var copy = tile
        copy.prefix = labelPrefix(for: provider)
        return copy
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center, spacing: DS.Spacing.sm) {
            HStack(spacing: 8) {
                Image("Logo")
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 26, height: 26)
                Text("TokenEater")
                    .font(DS.Typography.title1)
                    .foregroundStyle(DS.Palette.textPrimary)
            }

            // The plan badge, the freshness and the refresh button used to sit
            // here, which quietly made this Claude's header as well as the
            // app's. They now live in each provider's section header.

            // No plan badges here any more: a headed section names its plan
            // at the end of its header, and an unheaded one in its footer's
            // tier pill, so each plan shows once.

            if vendorStatusStore.isDegraded, let status = vendorStatusStore.claudeStatus {
                statusPill(status)
            }

            Spacer()

            // Always present now. It was gated on having two providers back
            // when each provider's own bar carried a refresh of its own; those
            // bars are gone, so gating it left a provider mode with no way to
            // refresh at all. It refreshes whatever is visible, which in a
            // provider mode is that one provider.
            if !visibleProviders.isEmpty {
                arrangeControls
                Button {
                    // Every column on the page: each Claude account's own
                    // store, and Codex. In Claude mode the page's store is
                    // the focused account's.
                    for column in columns {
                        switch column {
                        case .claude(let account):
                            let store = settingsStore.activeProviderMode == .claude
                                ? usageStore
                                : (accountsStore.usageStore(for: account) ?? usageStore)
                            Task { await store.refresh(force: true) }
                        case .codex:
                            Task { await codexStore.refresh(force: true) }
                        case .muse:
                            Task { await museStore.refresh(force: true) }
                        case .antigravity:
                            Task { await antigravityStore.refresh(force: true) }
                        }
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(refreshHovering ? DS.Palette.accentHistory : DS.Palette.textSecondary)
                        .frame(width: 26, height: 26)
                        .background(
                            Circle()
                                .fill(refreshHovering
                                      ? DS.Palette.accentHistory.opacity(0.18)
                                      : DS.Palette.glassFill)
                                .overlay(
                                    Circle().stroke(
                                        refreshHovering
                                            ? DS.Palette.accentHistory.opacity(0.55)
                                            : DS.Palette.glassBorder,
                                        lineWidth: 1
                                    )
                                )
                        )
                        .shadow(color: refreshHovering ? DS.Palette.accentHistory.opacity(0.55) : .clear,
                                radius: refreshHovering ? 8 : 0)
                        .scaleEffect(refreshHovering && !reduceMotion ? 1.05 : 1.0)
                }
                .buttonStyle(.plain)
                .help(String(localized: "dashboard.refreshAll"))
                .onHover { hovering in
                    withAnimation(DS.Motion.springSnap) { refreshHovering = hovering }
                }
            }
        }
        .padding(.horizontal, DS.Spacing.xs)
    }

    // MARK: - Arrange mode

    /// The page's way into arrange mode, and out of it: a round button like
    /// the refresh next to it, which becomes Done (and Reset, once anything
    /// was moved) while the mode is on. Escape leaves it too.
    @ViewBuilder
    private var arrangeControls: some View {
        if arrange.isArranging {
            if !settingsStore.dashboardArrangements.isEmpty {
                Button {
                    withAnimation(reduceMotion ? nil : DS.Motion.glide) {
                        settingsStore.resetDashboardArrangements()
                    }
                } label: {
                    arrangeLabel(String(localized: "dashboard.arrange.reset"), filled: false)
                }
                .buttonStyle(.plain)
                .help(String(localized: "dashboard.arrange.reset.help"))
            }
            Button {
                withAnimation(reduceMotion ? nil : DS.Motion.glide) { arrange.isArranging = false }
            } label: {
                arrangeLabel(String(localized: "dashboard.arrange.done"), filled: true)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .help(String(localized: "tooltip.dashboard.arrange.done"))
        } else {
            Button {
                withAnimation(reduceMotion ? nil : DS.Motion.glide) { arrange.isArranging = true }
            } label: {
                Image(systemName: "rectangle.3.group")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(arrangeHovering ? DS.Palette.accentHistory : DS.Palette.textSecondary)
                    .frame(width: 26, height: 26)
                    .background(
                        Circle()
                            .fill(arrangeHovering ? DS.Palette.accentHistory.opacity(0.18) : DS.Palette.glassFill)
                            .overlay(
                                Circle().stroke(
                                    arrangeHovering ? DS.Palette.accentHistory.opacity(0.55) : DS.Palette.glassBorder,
                                    lineWidth: 1
                                )
                            )
                    )
            }
            .buttonStyle(.plain)
            .help(String(localized: "dashboard.arrange.help"))
            .accessibilityLabel(String(localized: "dashboard.arrange"))
            .onHover { hovering in
                withAnimation(DS.Motion.springSnap) { arrangeHovering = hovering }
            }
        }
    }

    private func arrangeLabel(_ title: String, filled: Bool) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(filled ? DS.Palette.accentHistory : DS.Palette.textSecondary)
            .padding(.horizontal, 12)
            .frame(height: 26)
            .background(
                Capsule()
                    .fill(filled ? DS.Palette.accentHistory.opacity(0.16) : DS.Palette.glassFill)
                    .overlay(
                        Capsule().stroke(
                            filled ? DS.Palette.accentHistory.opacity(0.55) : DS.Palette.glassBorder,
                            lineWidth: 1
                        )
                    )
            )
            .contentShape(Capsule())
    }

    /// What a drag does, said once under the header while the mode is on.
    private var arrangeHint: some View {
        Text(isComparing
             ? String(localized: "dashboard.arrange.hint")
             : String(localized: "dashboard.arrange.hint.solo"))
            .font(.system(size: 11))
            .foregroundStyle(DS.Palette.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, DS.Spacing.xs)
    }

    /// Compact Claude service-status pill, shown inline in the header only when
    /// Claude is degraded/down. Living in the header (instead of a full-width
    /// card below it) keeps it from adding a row that could push the dashboard
    /// into scrolling. Links to the status page; the incident name is in the
    /// tooltip, and the tint scales orange (degraded) -> red (down).
    @ViewBuilder
    private func statusPill(_ status: VendorStatus) -> some View {
        let tint = status.health == .down ? DS.Palette.semanticError : DS.Palette.semanticWarning
        let label = status.health == .down
            ? String(localized: "dashboard.status.down")
            : String(localized: "dashboard.status.degraded")
        Link(destination: status.statusPageURL) {
            HStack(spacing: 5) {
                Circle()
                    .fill(tint)
                    .frame(width: 6, height: 6)
                Text(label)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(DS.Palette.textSecondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(tint.opacity(0.12))
                    .overlay(
                        Capsule(style: .continuous)
                            .stroke(tint.opacity(0.35), lineWidth: 0.6)
                    )
            )
        }
        .buttonStyle(.plain)
        .help(status.activeIncidents.first?.name ?? label)
    }

    // MARK: - Hero tile

    private var heroTile: some View {
        let window = claudeHeroWindow
        let isSession = window == .session
        let pct = isSession ? usageStore.fiveHourPct : usageStore.sevenDayPct
        let resetDate = isSession
            ? usageStore.lastUsage?.fiveHour?.resetsAtDate
            : usageStore.lastUsage?.sevenDay?.resetsAtDate
        let resetText = isSession ? usageStore.fiveHourReset : usageStore.sevenDayReset
        // A login that no longer answers keeps its last numbers, greyed and
        // dated: no risk colour, no pace, no countdown that may have passed.
        // One that never had any reads "--", greyed the same way.
        let lastNumbers = usageStore.lastNumbersDate
        let hasNumbers = !usageStore.hasNoNumbers
        let muted = lastNumbers != nil || !hasNumbers
        let gaugeColor = muted
            ? DS.Palette.textSecondary
            : gaugeColor(pct: pct, resetDate: resetDate, windowDuration: window.duration)
        let gaugeGradient = muted
            ? LinearGradient(colors: [DS.Palette.textSecondary, DS.Palette.textTertiary],
                             startPoint: .topLeading, endPoint: .bottomTrailing)
            : gaugeGradient(pct: pct, resetDate: resetDate, windowDuration: window.duration)
        let zone = muted ? nil : (isSession ? usageStore.fiveHourPacing?.zone : usageStore.pacingResult?.zone)
        let pacing = muted ? nil : (isSession ? usageStore.fiveHourPacing : usageStore.pacingResult)
        // Ambient tint follows the gauge color so the wash, the big
        // number, and the ring all read as a single signal.
        let accent = gaugeColor

        // The back face plots the window's recorded trajectory: the 5-hour
        // readings, or on a plan without a session window, whose card always
        // shows the week, the weekly ones (`UsageStore.weeklySamples`), so
        // such an account keeps its pace graph and live column. A card merely
        // pinned to Weekly keeps 6.1's front-only behaviour.
        let hasBack = isSession || !usageStore.hasSessionWindow
        return Button {
            guard hasBack else { return }
            triggerHeroFlip()
        } label: {
            ZStack {
                if heroFlipped && hasBack {
                    heroBackContent(
                        gaugeColor: gaugeColor,
                        zone: zone,
                        pacing: pacing,
                        window: window
                    )
                } else {
                    heroFrontContent(
                        pct: pct,
                        gaugeColor: gaugeColor,
                        gaugeGradient: gaugeGradient,
                        zone: zone,
                        window: window,
                        resetText: resetText,
                        resetDate: resetDate,
                        lastNumbers: lastNumbers,
                        hasNumbers: hasNumbers
                    )
                }
            }
            // Snap swap (no implicit animation) so the new face is in
            // place at the blur peak rather than crossfading.
            .animation(nil, value: heroFlipped)
            .padding(DS.Spacing.lg)
            .frame(height: 200)
            .blur(radius: heroBlurProgress * 14.0)
            .background(
                ZStack {
                    // No `.ultraThinMaterial` here, deliberately, and it is
                    // not an oversight to fix. The two glance cards are the
                    // only ones in the app whose width animates, and a
                    // material re-blurs its backdrop on every frame of that
                    // resize, which is what made a mode switch feel like it
                    // was stuttering. It was also buying nothing: behind it
                    // sits `dsWindowBackground`, a two-stop linear gradient,
                    // and a blurred linear gradient is the same gradient. The
                    // 15% the fill lets through shows it directly now.
                    RoundedRectangle(cornerRadius: DS.Radius.cardLg)
                        .fill(DS.Palette.bgElevated.opacity(0.85))
                    RoundedRectangle(cornerRadius: DS.Radius.cardLg)
                        .fill(
                            LinearGradient(
                                colors: [accent.opacity(heroHover ? 0.10 : 0.05), .clear],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.cardLg)
                    .stroke(accent.opacity(heroHover ? 0.40 : 0.18), lineWidth: 1)
            )
            .dsShadow(heroHover ? DS.Shadow.lift : DS.Shadow.subtle)
        }
        .buttonStyle(CardPressStyle(isHovered: heroHover, accent: accent, cornerRadius: DS.Radius.cardLg))
        .onHover { hovering in
            withAnimation(DS.Motion.springSnap) { heroHover = hovering }
        }
        // A card that changes window (a choice, or the plan losing its
        // session window) shows its new front, not the old window's back.
        .onChange(of: window) { _, _ in heroFlipped = false }
        // In words: the window, its usage and reset, its pace, and the two
        // gestures the card does not show.
        .help(DashboardTooltips.lines(
            DashboardTooltips.usage(
                window: window.localizedLabel, pct: pct, countdown: resetText, resetDate: resetDate,
                windowDuration: window.duration, hasNumbers: hasNumbers, lastNumbersDate: lastNumbers
            ),
            DashboardTooltips.pace(pacing),
            String(localized: hasBack ? "tooltip.dashboard.hero.flip" : "tooltip.dashboard.hero.menu")
        ))
    }

    @ViewBuilder
    private func heroFrontContent(
        pct: Int, gaugeColor: Color, gaugeGradient: LinearGradient, zone: PacingZone?,
        window: ClaudeHeroWindow, resetText: String, resetDate: Date?, lastNumbers: Date?,
        hasNumbers: Bool
    ) -> some View {
        ProviderHeroFace(
            provider: .claude,
            windowLabel: window.localizedLabel,
            pct: pct,
            gaugeColor: gaugeColor,
            gaugeGradient: gaugeGradient,
            zone: zone,
            resetText: resetText,
            resetDate: resetDate,
            name: accountName,
            lastNumbersDate: lastNumbers,
            hasNumbers: hasNumbers,
            namesResetDay: !usageStore.hasSessionWindow,
            limitReached: hasNumbers && lastNumbers == nil && pct >= 100
        )
    }

    /// Hero back face. Left side = pacing graph (equilibrium diagonal +
    /// trajectory + delta fill zone); right side = live session activity.
    /// Reset date stays on the front - no duplication.
    @ViewBuilder
    private func heroBackContent(
        gaugeColor: Color,
        zone: PacingZone?,
        pacing: PacingResult?,
        window: ClaudeHeroWindow
    ) -> some View {
        // The live column gives way before the graph does: full, then
        // without its caption, then gone, so a narrow column keeps a graph
        // wide enough to read and a header that is not cut.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: DS.Spacing.lg) {
                heroBackPacing(gaugeColor: gaugeColor, zone: zone, pacing: pacing, window: window)
                    .frame(minWidth: 170, maxWidth: .infinity, alignment: .leading)
                heroBackLive(gaugeColor: gaugeColor, compact: false)
            }
            HStack(alignment: .center, spacing: DS.Spacing.md) {
                heroBackPacing(gaugeColor: gaugeColor, zone: zone, pacing: pacing, window: window)
                    .frame(minWidth: 150, maxWidth: .infinity, alignment: .leading)
                heroBackLive(gaugeColor: gaugeColor, compact: true)
            }
            heroBackPacing(gaugeColor: gaugeColor, zone: zone, pacing: pacing, window: window)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }


    @ViewBuilder
    private func heroBackPacing(gaugeColor: Color, zone: PacingZone?, pacing: PacingResult?, window: ClaudeHeroWindow) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            HStack(spacing: DS.Spacing.xs) {
                ProviderGlyph(provider: .claude, size: 11)
                    .foregroundStyle(gaugeColor)
                    .dsGlow(gaugeColor, radius: 4, opacity: 0.6)
                HeroPacingTitle(name: columnName(for: .claude), window: window)
                    .lineLimit(1)
                    .font(DS.Typography.micro)
                    .tracking(1.5)
                    .foregroundStyle(DS.Palette.textSecondary)
                Spacer(minLength: 0)
                if let pacing {
                    Text(String(format: "%+.1f%%", pacing.delta))
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(pacing.delta > 0 ? DS.Palette.semanticWarning : DS.Palette.brandPrimary)
                        .monospacedDigit()
                }
            }

            if let pacing {
                HeroPacingGraph(
                    actualUsage: pacing.actualUsage,
                    expectedUsage: pacing.expectedUsage,
                    deltaColor: pacing.delta > 0 ? DS.Palette.semanticWarning : DS.Palette.brandPrimary,
                    trajectoryColor: gaugeColor,
                    trajectory: window == .session
                        ? PacingSampleBuffer.trajectory(
                            usageStore.sessionSamples,
                            resetDate: usageStore.lastUsage?.fiveHour?.resetsAtDate,
                            windowDuration: window.duration
                        )
                        : PacingSampleBuffer.trajectory(
                            usageStore.weeklySamples,
                            resetDate: usageStore.lastUsage?.sevenDay?.resetsAtDate,
                            windowDuration: window.duration,
                            // The week's pace counts active time only when
                            // a schedule is set; the curve follows it.
                            activeDays: usageStore.pacingSchedule.effectiveActiveDays,
                            activeHours: usageStore.pacingSchedule.effectiveHours
                        )
                )
                .frame(maxWidth: .infinity)
                .frame(height: 92)
                .help(String(localized: "tooltip.dashboard.heroBack.graph"))
            } else {
                Spacer(minLength: 0)
                Text(String(localized: "dashboard.hero.back.noPacing"))
                    .font(.system(size: 10))
                    .foregroundStyle(DS.Palette.textTertiary)
                Spacer(minLength: 0)
            }

            if let zone {
                HStack(spacing: 6) {
                    Image(systemName: zoneGlyph(for: zone))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(themeStore.current.pacingColor(for: zone))
                    Text(zoneLabel(zone).uppercased())
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1)
                        .foregroundStyle(themeStore.current.pacingColor(for: zone))
                }
            }
        }
    }

    /// Right column: live session activity. Sessions count is the headline
    /// number; top model fills the line below. Pulls from SessionStore (kept
    /// in sync by the overlay watcher), narrowed to the sessions running in
    /// this card's account folder.
    private func heroBackLive(gaugeColor: Color, compact: Bool) -> some View {
        VStack(alignment: .trailing, spacing: 6) {
            Text(String(localized: "dashboard.hero.back.live"))
                .font(DS.Typography.micro)
                .tracking(1.2)
                .foregroundStyle(DS.Palette.textTertiary)

            let count = sessionStore.activeSessions(for: heroAccount).count
            Text("\(count)")
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .foregroundStyle(count > 0 ? DS.Palette.textPrimary : DS.Palette.textTertiary)
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(count)))
                .animation(DS.Motion.springLiquid, value: count)
            if !compact {
                Text(count == 1
                     ? String(localized: "dashboard.hero.back.activeSession")
                     : String(localized: "dashboard.hero.back.activeSessions"))
                    .font(.system(size: 9, weight: .medium))
                    .tracking(0.8)
                    .foregroundStyle(DS.Palette.textTertiary)
                    .textCase(.uppercase)
            }

            if let topModel = sessionStore.topActiveModelName(for: heroAccount) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(gaugeColor)
                        .frame(width: 5, height: 5)
                    Text(topModel)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(DS.Palette.textSecondary)
                        .lineLimit(1)
                }
                .padding(.top, 2)
            }
        }
        .frame(width: compact ? 84 : 160, height: 160)
        .help(String(localized: "tooltip.dashboard.heroBack.live"))
    }

    private func statValue(label: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 8, weight: .bold))
                .tracking(1)
                .foregroundStyle(DS.Palette.textTertiary)
            Text(value)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(color)
                .monospacedDigit()
        }
    }

    private func triggerHeroFlip() {
        guard !heroFlipping else { return }
        heroFlipping = true
        withAnimation(.easeIn(duration: 0.16)) { heroBlurProgress = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
            heroFlipped.toggle()
            withAnimation(.easeOut(duration: 0.24)) { heroBlurProgress = 0 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) {
                heroFlipping = false
            }
        }
    }

    // MARK: - Metrics grid

    private func grid(of tiles: [TileDescriptor]) -> some View {
        // Width-filling rows instead of a fixed 3-column grid: the number of
        // secondary tiles varies (Opus/Cowork are shown only when their
        // API bucket exists), so a fixed grid left an empty trailing cell when
        // the count was not a multiple of 3. Each row's tiles stretch to fill
        // the full width, so there is never a hole regardless of tile count.
        // Two per row at most in a column that shares the page, see
        // `DashboardTileGrid`.
        DashboardTileGrid(tiles: tiles) { tile in
            metricTile(tile)
        }
    }

    private func metricTile(_ tile: TileDescriptor) -> some View {
        MetricTile(
            id: tile.id,
            label: tile.label,
            labelPrefix: tile.prefix,
            icon: tile.icon,
            pct: tile.pct,
            resetText: tile.resetText,
            resetDate: tile.resetDate,
            windowDuration: tile.windowDuration,
            smartEnabled: settingsStore.smartColorEnabled,
            pacingMargin: Double(settingsStore.pacingMargin),
            smartProfile: settingsStore.smartColorProfile,
            themeStore: themeStore,
            insights: hasRichBack(tileId: tile.id)
                ? insightsStore.snapshot(for: tileFamily(for: tile.id))
                : nil,
            insightsLoaded: insightsStore.hasLoaded,
            lastNumbersDate: tile.lastNumbersDate,
            hasNumbers: tile.hasNumbers,
            limitReached: tile.limitReached
        )
    }

    /// The Opus weekly countdown, nil when the limit carries no reset.
    private var opusResetText: String? {
        guard let reset = usageStore.lastUsage?.sevenDayOpus?.resetsAtDate else { return nil }
        let relative = ResetCountdownFormatter.weekly(from: reset).relative
        return relative.isEmpty ? nil : relative
    }

    private var secondaryTiles: [TileDescriptor] {
        let weekWindow: TimeInterval = 7 * 86_400
        var tiles: [TileDescriptor] = [
            TileDescriptor(
                id: "weekly",
                label: String(localized: "metric.weekly"),
                icon: "calendar",
                pct: usageStore.sevenDayPct,
                resetText: usageStore.sevenDayReset,
                resetDate: usageStore.lastUsage?.sevenDay?.resetsAtDate,
                windowDuration: weekWindow
            )
        ]
        // Sonnet only exists as a dedicated weekly pool on some plans; on the
        // others the API returns no bucket and the tile would sit at a
        // meaningless permanent 0%. Gate it like Opus/Cowork/Fable below.
        if usageStore.hasSonnet {
            tiles.append(TileDescriptor(
                id: "sonnet",
                label: String(localized: "metric.sonnet"),
                icon: "text.quote",
                pct: usageStore.sonnetPct,
                resetText: usageStore.sonnetReset.isEmpty ? nil : usageStore.sonnetReset,
                resetDate: usageStore.lastUsage?.sevenDaySonnet?.resetsAtDate,
                windowDuration: weekWindow
            ))
        }
        if usageStore.hasOpus {
            tiles.append(TileDescriptor(
                id: "opus",
                label: "Opus",
                icon: "brain.head.profile",
                pct: usageStore.opusPct,
                resetText: opusResetText,
                resetDate: usageStore.lastUsage?.sevenDayOpus?.resetsAtDate,
                windowDuration: weekWindow
            ))
        }
        if usageStore.hasCowork {
            tiles.append(TileDescriptor(
                id: "cowork",
                label: "Cowork",
                icon: "person.2.fill",
                pct: usageStore.coworkPct,
                resetText: nil,
                resetDate: nil,
                windowDuration: weekWindow
            ))
        }
        if usageStore.hasFable {
            tiles.append(TileDescriptor(
                id: "fable",
                label: String(localized: "metric.fable"),
                icon: "books.vertical.fill",
                pct: usageStore.fablePct,
                resetText: usageStore.fableReset.isEmpty ? nil : usageStore.fableReset,
                resetDate: usageStore.lastUsage?.sevenDayFable?.resetsAtDate,
                windowDuration: weekWindow
            ))
        }
        return tiles
    }

    // MARK: - Pacing row

    private func pacingCard(pacing: PacingResult, label: String, shortLabel: String, prefix: String?, icon: String, showWorkweekBadge: Bool = false, showCooldown: Bool = false) -> some View {
        let tint = themeStore.current.pacingColor(for: pacing.zone)
        let sign = pacing.delta >= 0 ? "+" : ""
        // "back to 0% in 3d 14h" when ahead of pace (#245). Takes the caption
        // line in place of the flavor message: when you're over, the ETA to
        // catch back down is the more useful signal. nil when at/under pace.
        let cooldownText: String? = showCooldown ? cooldownCaption(for: pacing) : nil
        let schedule = settingsStore.pacingSchedule
        let offRanges: [ClosedRange<Double>] = (showWorkweekBadge && schedule.isActive)
            ? (pacing.resetDate.map { schedule.offDayRanges(resetDate: $0) } ?? [])
            : []
        let nowInOffDay = showWorkweekBadge && schedule.isOffDay(Date())
        // Calendar-time position for the "now" marker so it aligns with the
        // off-day hatch (#194). nil keeps the active-time expected position.
        let markerFraction: Double? = (showWorkweekBadge && schedule.isActive)
            ? pacing.resetDate.map { schedule.nowFraction(resetDate: $0) }
            : nil
        return VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            // The label and the delta side by side while both fit whole; in
            // a card too narrow for that (one that shares its row), the
            // short label over the delta.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: DS.Spacing.xs) {
                    VStack(alignment: .leading, spacing: DS.Spacing.xxs) {
                        HStack(spacing: DS.Spacing.xs) {
                            Image(systemName: icon)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(tint)
                            DashboardCardLabel(label: label, prefix: prefix)
                            if showWorkweekBadge {
                                WorkweekBadge(schedule: settingsStore.pacingSchedule, tint: DS.Palette.textTertiary)
                            }
                        }
                        HStack(spacing: DS.Spacing.xxs) {
                            Circle()
                                .fill(tint)
                                .frame(width: 5, height: 5)
                                .dsGlow(tint, radius: 3, opacity: 1.0)
                            Text(zoneLabel(pacing.zone))
                                .font(.system(size: 9, weight: .bold))
                                .tracking(1.2)
                                .foregroundStyle(tint)
                        }
                    }
                    Spacer()
                    Text("\(sign)\(Int(pacing.delta))%")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(tint)
                        .dsGlow(tint, radius: 5, opacity: 0.45)
                        .contentTransition(.numericText(value: pacing.delta))
                        .animation(DS.Motion.springLiquid, value: pacing.delta)
                }
                PacingCompactHeader(icon: icon, label: shortLabel, delta: "\(sign)\(Int(pacing.delta))%", tint: tint)
            }

            pacingTrack(actual: pacing.actualUsage, expected: pacing.expectedUsage, tint: tint, offDayRanges: offRanges, nowInOffDay: nowInOffDay, markerFraction: markerFraction)

            if let cooldownText {
                Text(cooldownText)
                    .font(DS.Typography.label)
                    .foregroundStyle(tint.opacity(0.85))
                    .lineLimit(1)
            } else if !pacing.message.isEmpty {
                Text(pacing.message)
                    .font(DS.Typography.label)
                    .foregroundStyle(tint.opacity(0.85))
                    .lineLimit(1)
            } else {
                Text(" ")
                    .font(DS.Typography.label)
                    .foregroundStyle(.clear)
                    .lineLimit(1)
            }
        }
        .padding(DS.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: DS.Radius.card)
                    .fill(DS.Palette.bgElevated.opacity(0.85))
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: DS.Radius.card))
                RoundedRectangle(cornerRadius: DS.Radius.card)
                    .fill(LinearGradient(colors: [tint.opacity(0.06), .clear], startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.card)
                .stroke(tint.opacity(0.2), lineWidth: 1)
        )
        .dsShadow(DS.Shadow.subtle)
        .help(DashboardTooltips.pacingCard(label: label, pacing: pacing))
    }

    /// "back to 0% in 3d 14h" while ahead of pace, nil at or under it.
    private func cooldownCaption(for pacing: PacingResult) -> String? {
        guard let cooling = pacing.coolingDate else { return nil }
        let relative = ResetCountdownFormatter.weekly(from: cooling).relative
        return relative.isEmpty ? nil : String(format: String(localized: "pacing.cooldown"), relative)
    }

    private func pacingTrack(actual: Double, expected: Double, tint: Color, offDayRanges: [ClosedRange<Double>] = [], nowInOffDay: Bool = false, markerFraction: Double? = nil) -> some View {
        let clampedActual = min(max(actual, 0), 100)
        let clampedExpected = min(max(expected, 0), 100)
        return GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(DS.Palette.glassFillHi)
                    .frame(height: 6)
                if !offDayRanges.isEmpty {
                    OffDayHatch(ranges: offDayRanges, cornerRadius: 3)
                        .frame(height: 6)
                }
                RoundedRectangle(cornerRadius: 3)
                    .fill(LinearGradient(colors: [tint.opacity(0.7), tint], startPoint: .leading, endPoint: .trailing))
                    .frame(width: geo.size.width * CGFloat(clampedActual) / 100, height: 6)
                    .dsGlow(tint, radius: 4, opacity: 0.4)
                Rectangle()
                    .fill(Color.white.opacity(nowInOffDay ? 0.4 : 0.85))
                    .frame(width: 2, height: 12)
                    .offset(x: (markerFraction.map { geo.size.width * CGFloat(min(max($0, 0), 1)) } ?? (geo.size.width * CGFloat(clampedExpected) / 100)) - 1, y: -3)
                    .dsGlow(.white, radius: 2, opacity: nowInOffDay ? 0.15 : 0.4)
            }
        }
        .frame(height: 12)
        .animation(DS.Motion.springLiquid, value: actual)
        .animation(DS.Motion.springLiquid, value: expected)
    }

    // MARK: - Service status

    // MARK: - Extra usage

    private func extraUsageTile(_ extra: ExtraUsage) -> some View {
        let used = extra.usedCredits ?? 0
        let limit = extra.monthlyLimit ?? 0
        let pct = extra.utilization.map { Int($0) } ?? (limit > 0 ? Int(used / limit * 100) : 0)
        let currency = extra.currency ?? "USD"
        // Same threshold ladder + theme palette as the menu bar / popover /
        // widgets. Extra Credits has no reset window, so it never uses Smart
        // Color; the static gauge thresholds keep every surface in agreement.
        // No monthly limit: a percentage of nothing would read as a reassuring
        // 0 %. Show the amount actually spent instead: neutral while nothing is
        // spent, in the warning colour once something is.
        let uncapped = extra.isUncapped
        let spent = CurrencyFormatter.formatMinorUnits(used, currencyCode: currency, locale: Locale(identifier: "en_US"))
        // Grey while these are the last numbers of a login that no longer
        // answers: a frozen amount carries no risk colour.
        let tint: Color = usageStore.lastNumbersDate != nil ? DS.Palette.textTertiary : uncapped
            ? (used > 0
                ? themeStore.current.gaugeColor(for: Double(themeStore.thresholds.warningPercent), thresholds: themeStore.thresholds)
                : DS.Palette.textSecondary)
            : themeStore.current.gaugeColor(for: Double(pct), thresholds: themeStore.thresholds)

        return VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            HStack {
                Text(String(localized: "dashboard.extra.title"))
                    .font(DS.Typography.title2)
                    .foregroundStyle(DS.Palette.textPrimary)
                Spacer()
                Text(uncapped ? spent : "\(pct)%")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .dsGlow(tint, radius: 4, opacity: 0.45)
            }
            if limit > 0 {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(DS.Palette.glassFillHi)
                        RoundedRectangle(cornerRadius: 3)
                            .fill(LinearGradient(colors: [tint.opacity(0.7), tint], startPoint: .leading, endPoint: .trailing))
                            .frame(width: geo.size.width * CGFloat(min(max(pct, 0), 100)) / 100)
                    }
                }
                .frame(height: 6)
                HStack(spacing: DS.Spacing.xs) {
                    Text(CurrencyFormatter.formatMinorUnits(used, currencyCode: currency, locale: Locale(identifier: "en_US")))
                        .font(DS.Typography.label)
                        .foregroundStyle(DS.Palette.textSecondary)
                    Text(String(localized: "dashboard.extra.separator"))
                        .font(DS.Typography.label)
                        .foregroundStyle(DS.Palette.textTertiary)
                    Text(CurrencyFormatter.formatMinorUnits(limit, currencyCode: currency, locale: Locale(identifier: "en_US")))
                        .font(DS.Typography.label)
                        .foregroundStyle(DS.Palette.textSecondary)
                    Spacer()
                    Text(String(localized: "dashboard.extra.monthly"))
                        .font(DS.Typography.label)
                        .foregroundStyle(DS.Palette.textTertiary)
                }
            } else {
                // The tile only shows while the pool is enabled, so no limit here
                // always means uncapped. Where the bar would be: an open dotted
                // line, the same shape the popover and the widgets draw.
                DottedBar(lineWidth: 6, color: tint)
                    .frame(height: 6)
                Text(String(localized: "dashboard.extra.uncapped"))
                    .font(DS.Typography.label)
                    .foregroundStyle(tint)
            }
        }
        .padding(DS.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsGlass(radius: DS.Radius.card)
        .dsShadow(DS.Shadow.subtle)
    }

    // MARK: - Footer pills

    private var footerPills: some View {
        DashboardPillRow(pills: claudePills)
    }

    private var claudePills: [DashboardPill] {
        var pills: [DashboardPill] = []
        if let value = Self.claudeTier(of: usageStore) {
            pills.append(DashboardPill(id: "tier", icon: "sparkles", label: String(localized: "dashboard.tier"),
                                       value: value, tint: DS.Palette.accentStats,
                                       help: String(format: String(localized: "tooltip.dashboard.pill.tier"), value)))
        }
        if let org = usageStore.organizationName {
            pills.append(DashboardPill(id: "org", icon: "building.2.fill", label: String(localized: "dashboard.org"),
                                       value: org, tint: DS.Palette.accentHistory,
                                       help: String(format: String(localized: "tooltip.dashboard.pill.org"), org)))
        }
        return pills
    }

    // MARK: - Helpers

    /// Smart-aware gauge color helper. When the user enabled "Smart Color" in
    /// Themes, uses the risk-aware formula (utilization x time-to-reset);
    /// otherwise falls back to the static threshold ramp.
    private func gaugeColor(pct: Int, resetDate: Date?, windowDuration: TimeInterval) -> Color {
        GaugeColorResolver.color(
            mode: GaugeColorResolver.mode(smartColorEnabled: settingsStore.smartColorEnabled, windowDuration: windowDuration),
            utilization: pct,
            resetDate: resetDate,
            windowDuration: windowDuration,
            theme: themeStore.current,
            thresholds: themeStore.thresholds,
            pacingMargin: Double(settingsStore.pacingMargin),
            profile: settingsStore.smartColorProfile
        )
    }

    private func gaugeGradient(pct: Int, resetDate: Date?, windowDuration: TimeInterval) -> LinearGradient {
        GaugeColorResolver.gradient(
            mode: GaugeColorResolver.mode(smartColorEnabled: settingsStore.smartColorEnabled, windowDuration: windowDuration),
            utilization: pct,
            resetDate: resetDate,
            windowDuration: windowDuration,
            theme: themeStore.current,
            thresholds: themeStore.thresholds,
            pacingMargin: Double(settingsStore.pacingMargin),
            profile: settingsStore.smartColorProfile,
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private func zoneGlyph(for zone: PacingZone?) -> String {
        ProviderHeroFace.zoneGlyph(for: zone)
    }

    private func zoneLabel(_ zone: PacingZone) -> String {
        switch zone {
        case .chill:   String(localized: "pacing.zone.chill")
        case .onTrack: String(localized: "pacing.zone.ontrack")
        case .warning: String(localized: "pacing.zone.warning")
        case .hot:     String(localized: "pacing.zone.hot")
        }
    }

    private func refreshLastUpdateText() {
        if let date = usageStore.lastUpdate {
            lastUpdateText = date.formatted(.relative(presentation: .named))
        }
    }
}

// MARK: - Plan badges

/// A section's plan at the end of its column header ("Max 5x", "BUSINESS",
/// "Power Usage"). The header already names whose plan it is, so the badge
/// is the plan alone.
private struct DashboardPlanBadge: View {
    let plan: String
    let tint: Color

    var body: some View {
        Text(plan)
            .font(.system(size: 9, weight: .bold))
            .tracking(0.5)
            .lineLimit(1)
            .foregroundStyle(DS.Palette.textPrimary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.input, style: .continuous)
                    .fill(tint.opacity(0.22))
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.input, style: .continuous)
                            .stroke(tint.opacity(0.45), lineWidth: 0.6)
                    )
            )
            .help(String(format: String(localized: "tooltip.dashboard.plan"), plan))
    }
}

/// A Claude section's plan badge. It observes the account's own store, since
/// an added account's tier arrives with its profile after the page drew.
private struct ClaudeColumnPlan: View {
    @ObservedObject var store: UsageStore

    var body: some View {
        if let tier = MonitoringView.claudeTier(of: store) {
            DashboardPlanBadge(plan: tier, tint: DS.Palette.brandPrimary)
        }
    }
}

/// The hero back's "PACING", with the section's name in front, as the hero's
/// front says it, unless a header above the section names it already.
private struct HeroPacingTitle: View {
    let name: String
    /// The week's back says so: on the session's, "pacing" alone has always
    /// meant the 5-hour window.
    let window: MonitoringView.ClaudeHeroWindow
    @Environment(\.dashboardColumnHeaded) private var columnHeaded

    var body: some View {
        let pacing = (window == .weekly
            ? String(localized: "pacing.weekly.label")
            : String(localized: "pacing.label")).uppercased()
        Text(columnHeaded ? pacing : name.uppercased() + " · " + pacing)
    }
}
