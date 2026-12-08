import SwiftUI

/// What every window-based provider store (Codex, Muse) exposes to the views.
///
/// Claude is not one: its usage is a fixed set of named buckets with accounts,
/// pacing samples and per-model limits, read through `UsageStore`. A
/// window-based provider reports a list of rolling windows, and every surface
/// (menu bar segments, popover cells, dashboard section, notifications) draws
/// those the same way whoever serves them. Views reach a provider's store
/// through `WindowProviderStores.store(for:)` rather than naming the concrete
/// type, so adding such a provider is a new conformance plus a case in that
/// switch, not a new branch in every view.
@MainActor
protocol WindowedUsageStore: AnyObject {
    var provider: MetricProvider { get }
    var isEnabled: Bool { get }
    var windows: [RateWindowSnapshot] { get }
    /// The short plan name for the badge ("Plus", "Pro"), nil when unknown.
    var planLabel: String? { get }
    var limitReached: Bool { get }
    var lastUpdate: Date? { get }
    var isLoading: Bool { get }
    var errorState: AppErrorState { get }
    var hasConfig: Bool { get }
    var isAwaitingRefresh: Bool { get }
    var connectionStatus: String { get }

    func refresh(thresholds: UsageThresholds, force: Bool) async
    func resetConnection(thresholds: UsageThresholds) async -> ConnectionTestResult
}

extension WindowedUsageStore {
    func window(_ kind: RateWindowKind) -> RateWindowSnapshot? {
        windows.first { $0.kind == kind }
    }

    var session: RateWindowSnapshot? { window(.session) }
    var weekly: RateWindowSnapshot? { window(.weekly) }
}

extension CodexUsageStore: WindowedUsageStore {
    var provider: MetricProvider { .codex }
    var planLabel: String? { planType == .unknown ? nil : planType.displayLabel }
}

extension MuseUsageStore: WindowedUsageStore {
    var provider: MetricProvider { .muse }

    /// The plan badge's tint: Meta's blue, as Codex's badge wears its plan's
    /// colour.
    static let badgeTint = Color(hex: "#0866FF")
}
extension AntigravityUsageStore: WindowedUsageStore {
    var provider: MetricProvider { .antigravity }

    /// The plan badge's tint: Meta's blue, as Codex's badge wears its plan's
    /// colour.
    static let badgeTint = Color(hex: "#34A853")
}

/// The window-based provider stores, looked up by provider. A value type the
/// views build from their environment objects, so a view still observes each
/// store it reads through `@EnvironmentObject`.
@MainActor
struct WindowProviderStores {
    let codex: CodexUsageStore
    let muse: MuseUsageStore
    let antigravity: AntigravityUsageStore

    func store(for provider: MetricProvider) -> (any WindowedUsageStore)? {
        switch provider {
        case .claude: return nil
        case .codex: return codex
        case .muse: return muse
        case .antigravity: return antigravity
        }
    }

    /// The provider's window of that kind, nil while the provider is off or
    /// its plan has no such window.
    func window(_ provider: MetricProvider, _ kind: RateWindowKind) -> RateWindowSnapshot? {
        guard let store = store(for: provider), store.isEnabled else { return nil }
        return store.window(kind)
    }

    var all: [any WindowedUsageStore] {
        MetricProvider.allCases.compactMap(store(for:))
    }
}
