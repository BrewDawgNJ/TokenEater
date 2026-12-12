import SwiftUI

/// The one place the dashboard admits that a provider is not answering.
///
/// It used to live inside the Codex section, which the composable dashboard
/// replaced. Blocks render numbers, so an expired token drew a hero at 0%
/// with a cheerful empty grid under it and said nothing at all. A state
/// banner is not a block either: it belongs to no layout, Studio cannot hide
/// it, and it renders above the blocks in every mode.
///
/// Symmetric across providers because the two stores expose the same
/// `AppErrorState`. The row below it is for the window providers only:
/// they report their windows dynamically, so "connected but no window" is a
/// state Claude's fixed 5h/7d pair cannot be in.
///
/// A limit reached is not said here: the card of the window that hit it
/// wears a `DashboardLimitMark`, so the column keeps its height and the
/// mark sits on the number it is about. Only a provider that reports a
/// limit with no window to draw still says it in words.
struct ProviderStatusNotice: View {
    let provider: MetricProvider

    @EnvironmentObject private var usageStore: UsageStore
    @EnvironmentObject private var codexStore: CodexUsageStore
    @EnvironmentObject private var museStore: MuseUsageStore
    @EnvironmentObject private var antigravityStore: AntigravityUsageStore
    private var windowStores: WindowProviderStores { WindowProviderStores(codex: codexStore, muse: museStore, antigravity: antigravityStore) }

    var body: some View {
        if hasContent {
            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                if let errorMessage {
                    HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.xs) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10, weight: .semibold))
                        Text(errorMessage)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(DS.Typography.label)
                    .foregroundStyle(.orange)
                    CopyDiagnosticButton()
                }
                if showsLimitReached {
                    Label(String(localized: "codex.limitReached"), systemImage: "exclamationmark.circle.fill")
                        .font(DS.Typography.label)
                        .foregroundStyle(.red)
                }
                if showsNoWindows {
                    Text(noWindowsMessage)
                        .font(DS.Typography.label)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var hasContent: Bool {
        errorMessage != nil || showsLimitReached || showsNoWindows
    }

    /// Nil while the provider is fine, and nil as well for the calm case
    /// where the token is momentarily unreadable but a snapshot is still on
    /// screen: the app recovers from that by itself, and an alarm the user
    /// cannot act on is worse than no alarm. An hour after the login expired
    /// it no longer recovers by itself, and the notice says what to do (#268).
    private var errorMessage: String? {
        switch provider {
        case .claude:
            if usageStore.errorState == .tokenUnavailable, let since = usageStore.loginExpiredSince {
                let headline = String(format: String(localized: "error.login.expired"),
                                      since.formatted(.relative(presentation: .named)))
                return headline + ". " + usageStore.loginExpiredHint
            }
            if usageStore.isAwaitingRefresh {
                // Old numbers of a config folder whose expiry is unknown, so
                // the hour of calm never ends: say which command renews it,
                // as the greyed, dated numbers above already say it stopped.
                guard usageStore.lastNumbersDate != nil, usageStore.authFailureHint == nil,
                      UsageStore.renewCommand(scope: usageStore.credentialScope,
                                              home: ClaudeConfigDirResolver.realHome()) != nil
                else { return nil }
                return usageStore.loginExpiredHint
            }
            switch usageStore.errorState {
            case .tokenUnavailable:
                if let hint = usageStore.authFailureHint { return hint }
                let generic = String(localized: "error.banner.reauth.hint")
                // A config folder's login is renewed by one command naming
                // that folder: say it now rather than only after the hour of
                // calm, since with no numbers on screen there is no calm to keep.
                guard UsageStore.renewCommand(scope: usageStore.credentialScope,
                                              home: ClaudeConfigDirResolver.realHome()) != nil
                else { return generic }
                return generic + ". " + usageStore.loginExpiredHint
            case .rateLimited:      return String(localized: "error.banner.apiunavailable")
            case .networkError:     return String(localized: "error.network.generic")
            case .none:             return nil
            }
        case .codex:
            guard !codexStore.isAwaitingRefresh else { return nil }
            switch codexStore.errorState {
            case .tokenUnavailable: return codexStore.connectionStatus
            case .rateLimited:      return String(localized: "codex.error.rateLimited")
            case .networkError:     return String(localized: "error.network.generic")
            case .none:             return nil
            }
        case .muse:
            guard !museStore.isAwaitingRefresh else { return nil }
            switch museStore.errorState {
            // Not installed or logged out: the status line says which, and
            // names the command that fixes it.
            case .tokenUnavailable: return museStore.connectionStatus
            case .rateLimited, .networkError: return String(localized: "muse.error.generic")
            case .none:             return nil
            }
        case .antigravity:
            guard !antigravityStore.isAwaitingRefresh else { return nil }
            switch antigravityStore.errorState {
            // Not installed or logged out: the status line says which, and
            // names the command that fixes it.
            case .tokenUnavailable: return antigravityStore.connectionStatus
            case .rateLimited, .networkError: return String(localized: "antigravity.error.generic")
            case .none:             return nil
            }
        }
    }

    /// Only when no card can carry the mark.
    private var showsLimitReached: Bool {
        guard let store = windowStores.store(for: provider) else { return false }
        return store.limitReached && store.windows.isEmpty
    }

    private var showsNoWindows: Bool {
        guard let store = windowStores.store(for: provider) else { return false }
        // Muse's activity card already says why it has no percentage.
        if provider == .muse, museStore.emptyReason != nil { return false }
        return store.windows.isEmpty && store.errorState == .none && !store.isLoading
    }

    /// Codex says its plan reports no window; Muse says why it has nothing,
    /// in its own words when it gave some ("no usage yet in this window").
    private var noWindowsMessage: String {
        switch provider {
        case .muse: return museStore.emptyHint ?? museStore.connectionStatus
        case .antigravity: return antigravityStore.connectionStatus
        case .claude, .codex: return String(localized: "codex.test.noWindows")
        }
    }
}

/// The mark a card wears when its window is at its limit: a small warning
/// triangle after the card's label. On hover it says which quota is used up
/// and when it comes back.
struct DashboardLimitMark: View {
    var size: CGFloat = 10
    var tooltip: String = String(localized: "codex.limitReached")

    var body: some View {
        Image(systemName: "exclamationmark.triangle.fill")
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(DS.Palette.semanticError)
            // A little more than the glyph to hover: it is ten points wide.
            .frame(width: size + 6, height: size + 6)
            .contentShape(Rectangle())
            .help(tooltip)
            .accessibilityLabel(Text(tooltip))
    }

    /// "Session quota used up: limit reached. It resets in 1h37 (1:00 AM)."
    /// The reset goes when the window gives none.
    static func tooltip(window: String, countdown: String?, clock: String?) -> String {
        guard let countdown, !countdown.isEmpty else {
            return String(format: String(localized: "dashboard.limit.tooltip"), window)
        }
        guard let clock, !clock.isEmpty else {
            return String(format: String(localized: "dashboard.limit.tooltip.resets"), window, countdown)
        }
        return String(format: String(localized: "dashboard.limit.tooltip.resets.at"), window, countdown, clock)
    }
}
