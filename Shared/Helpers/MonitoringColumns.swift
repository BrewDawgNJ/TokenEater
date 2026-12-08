import Foundation

/// The sections of the dashboard and how they wrap.
///
/// All shows every section that runs, in the order Studio gives them: one per
/// running Claude account and Codex. A provider mode shows one: Claude mode
/// the account it is focused on, Codex mode Codex. Pure, so the order, the
/// fallbacks and the layout rules are unit tested; `MonitoringView` only lays
/// them out.
enum MonitoringColumns {
    /// - Parameters:
    ///   - sections: the running sections in display order (see
    ///     `SettingsStore.runningSections`): no Claude account while Claude
    ///     is off, no Codex while Codex is.
    ///   - focused: the account Claude mode shows. One that no longer runs
    ///     falls back to the main account.
    static func columns(mode: ProviderMode, focused: AccountID, sections: [HomeSection]) -> [HomeSection] {
        switch mode {
        case .all:
            return sections
        case .claude:
            let accounts = sections.compactMap { section -> AccountID? in
                if case .claude(let account) = section { return account }
                return nil
            }
            guard !accounts.isEmpty else { return [] }
            return [.claude(accounts.contains(focused) ? focused : .main)]
        case .codex:
            return sections.contains(.codex) ? [.codex] : []
        case .muse:
            return sections.contains(.muse) ? [.muse] : []
        case .antigravity:
            return sections.contains(.antigravity) ? [.antigravity] : []
        }
    }

    // MARK: - Layout

    /// The most sections a row ever holds: Claude, an added account, Codex,
    /// Muse and one more provider side by side on a wide display.
    static let maxPerRow = 5

    /// The narrowest a section may get and still sit next to one other.
    /// Below it the hero's number and the cards' labels start to truncate,
    /// so two sections stack whatever the layout asks for.
    static let minimumSideBySideWidth: CGFloat = 340

    /// The narrowest a section may get in a row of three or more. The
    /// hero sheds its ring and the cards go one per row before anything
    /// truncates, so a dense row can run narrower than a pair.
    static let minimumDenseWidth: CGFloat = 250

    /// The narrowest page that still puts `perRow` sections abreast. The
    /// view gives each candidate this minimum inside `ViewThatFits`, so a
    /// narrower page falls back to fewer per row, with no measured width
    /// stored.
    static func abreastMinimumWidth(perRow: Int, spacing: CGFloat) -> CGFloat {
        guard perRow > 1 else { return 0 }
        let each = perRow == 2 ? minimumSideBySideWidth : minimumDenseWidth
        return each * CGFloat(perRow) + spacing * CGFloat(perRow - 1)
    }

    /// The narrowest page that still puts two sections abreast.
    static func twoAbreastMinimumWidth(spacing: CGFloat) -> CGFloat {
        abreastMinimumWidth(perRow: 2, spacing: spacing)
    }

    /// Sections per row the layout asks for, before the width has a say.
    ///
    /// One section always has the page. Auto puts every section in one row
    /// when there are no more than `maxPerRow` (no row follows them, so
    /// different heights leave no hole). A column count asks for that many,
    /// never more than there are sections.
    static func perRow(layout: HomeLayout, sections: Int) -> Int {
        guard sections > 1 else { return 1 }
        switch layout {
        case .auto: return sections <= maxPerRow ? sections : 1
        default: return min(layout.columns ?? 1, sections)
        }
    }

    /// The row widths to try, widest first, for `ViewThatFits`. Auto keeps
    /// all in one row or stacks them, never a ragged second row; a column
    /// count gives way one column at a time down to stacked.
    static func candidates(layout: HomeLayout, sections: Int) -> [Int] {
        let wanted = perRow(layout: layout, sections: sections)
        guard wanted > 1 else { return [1] }
        if layout == .auto { return [wanted, 1] }
        return Array((1...wanted).reversed())
    }

    /// The sections row by row, in order.
    static func rows(_ sections: [HomeSection], perRow: Int) -> [[HomeSection]] {
        let size = max(1, perRow)
        return stride(from: 0, to: sections.count, by: size).map {
            Array(sections[$0 ..< min($0 + size, sections.count)])
        }
    }
}
