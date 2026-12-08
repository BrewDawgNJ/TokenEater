import SwiftUI

/// Muse counterpart of `CodexUsageStore`: owns the Muse usage state, drives its
/// own refresh loop and fires Muse notifications.
///
/// Simpler than the Codex store in one deliberate way: there is no token.
/// TokenEater asks the Muse CLI (`muse usage --json`), which holds and
/// refreshes its own Meta login, so there is no credentials cache, no 401
/// retry and no expiry clock here. Everything else (generation counter,
/// backoff, fast mode, wake refresh) mirrors the Codex store step for step so
/// the providers behave alike.
@MainActor
final class MuseUsageStore: ObservableObject {

    // MARK: - Published Properties

    /// Whether the user tracks Muse at all. Wired from `SettingsStore` by
    /// `StatusBarController`; nothing polls or notifies while this is false.
    @Published private(set) var isEnabled: Bool = false
    @Published private(set) var authState: MuseAuthState = .unknown
    @Published var hasConfig = false
    @Published var isLoading = false
    @Published var errorState: AppErrorState = .none
    @Published var lastUpdate: Date?

    /// Session window first, then weekly.
    @Published private(set) var windows: [RateWindowSnapshot] = []
    @Published private(set) var tier: String?
    @Published private(set) var limitReached: Bool = false
    /// The last payload that carried an allowance. An empty answer ("no usage
    /// yet") does not replace it, so the last numbers stay on screen.
    @Published private(set) var lastUsage: MuseUsageResponse?
    /// Why the latest answer had nothing to chart, if it had nothing.
    @Published private(set) var emptyReason: MuseEmptyReason?
    /// The CLI's own explanation for an empty answer, verbatim.
    @Published private(set) var emptyHint: String?
    /// Snapshot of the most recent failure, for the diagnostic report.
    @Published private(set) var lastAPIError: LastAPIError?
    /// Tokens from Muse's own logs, published only while the CLI reports no
    /// window (a login whose server sends no allowance): the dashboard draws
    /// these instead of a 0% that would read as "unused".
    @Published private(set) var localActivity: MuseLocalActivity?

    // MARK: - Public Properties

    var session: RateWindowSnapshot? { windows.first { $0.kind == .session } }
    var weekly: RateWindowSnapshot? { windows.first { $0.kind == .weekly } }

    var hasError: Bool { errorState != .none }

    var isDisconnected: Bool { errorState == .tokenUnavailable }

    /// Logged out while an older snapshot is still worth showing.
    var isAwaitingRefresh: Bool { errorState == .tokenUnavailable && lastUsage != nil }

    /// "Pro" for `muse_pro`; nil before the CLI named a tier.
    var planLabel: String? { MuseTierLabel.label(for: tier) }

    var pacingMargin: Int = 10 {
        didSet {
            if isEnabled { sharedFileService.updatePacingMargin(Double(pacingMargin)) }
        }
    }
    /// The name the user gave this provider in Settings, nil for its own,
    /// mirrored into the widget's file so the widget's header says it too.
    var displayName: String? {
        didSet {
            guard displayName != oldValue, isEnabled else { return }
            sharedFileService.updateDisplayName(displayName)
            WidgetReloader.scheduleReload()
        }
    }
    var pacingSchedule: PacingSchedule = .rolling
    var refreshIntervalSeconds: TimeInterval = 300
    var notifTogglesProvider: (() -> NotificationToggles?)?

    var connectionStatus: String {
        switch authState {
        case .notInstalled:
            return String(localized: "muse.status.notInstalled")
        case .unknown:
            return String(localized: "muse.status.checking")
        case .notLoggedIn:
            return String(localized: "muse.status.notLoggedIn")
        case .untrackable(let reason):
            switch reason {
            case .apiKey: return String(localized: "muse.status.apiKey")
            case .noAllowance: return String(localized: "muse.status.noAllowance")
            case .noUsageYet, .other: return emptyHint ?? String(localized: "muse.status.noUsage")
            }
        case .subscribed:
            var status = String(localized: "muse.status.connected")
            if let planLabel { status += " · " + planLabel }
            if emptyReason == .noUsageYet { status += " · " + String(localized: "muse.status.noUsageYet") }
            return status
        }
    }

    var cachedUsage: CachedMuseUsage? { sharedFileService.cachedUsage }

    var isInstalled: Bool { repository.isInstalled }

    // MARK: - Private Properties

    private let repository: MuseUsageRepositoryProtocol
    private let sharedFileService: MuseSharedFileServiceProtocol
    private let notificationService: NotificationServiceProtocol

    private var refreshGeneration = 0
    private var refreshTask: Task<Void, Never>?
    private var localActivityTask: Task<Void, Never>?
    private let localActivityLoader: (@Sendable () async -> MuseLocalActivity?)?
    private var autoRefreshTask: Task<Void, Never>?

    private(set) var currentSpeed: RefreshSpeed = .normal
    private var fastModeStart: Date?
    private(set) var retryAfterDate: Date?
    private var consecutiveFailures: Int = 0

    var effectiveInterval: TimeInterval {
        RateLimitBackoff.effectiveInterval(speed: currentSpeed, baseInterval: refreshIntervalSeconds)
    }

    // MARK: - Initializers

    init(
        repository: MuseUsageRepositoryProtocol = MuseUsageRepository(),
        sharedFileService: MuseSharedFileServiceProtocol = MuseSharedFileService(),
        notificationService: NotificationServiceProtocol = NotificationService(),
        localActivityLoader: (@Sendable () async -> MuseLocalActivity?)? = MuseUsageStore.loadLocalActivity
    ) {
        self.repository = repository
        self.sharedFileService = sharedFileService
        self.notificationService = notificationService
        self.localActivityLoader = localActivityLoader
        self.authState = repository.isInstalled ? .unknown : .notInstalled
    }

    // MARK: - Public Methods

    /// Turns the provider on or off at runtime. Turning it off stops polling,
    /// clears the published state and drops the widget payload and any
    /// scheduled Muse reminder.
    func setEnabled(_ enabled: Bool, thresholds: UsageThresholds = .default) {
        guard enabled != isEnabled else { return }
        refreshGeneration += 1
        isEnabled = enabled
        sharedFileService.updateEnabled(enabled)

        if enabled {
            sharedFileService.updatePacingMargin(Double(pacingMargin))
            sharedFileService.updateDisplayName(displayName)
            reloadConfig(thresholds: thresholds)
            startAutoRefresh(thresholds: thresholds)
        } else {
            stopAutoRefresh()
            refreshTask?.cancel()
            resetState()
            notificationService.cancelMuseReminders()
        }
        WidgetReloader.scheduleReload()
    }

    func reloadConfig(thresholds: UsageThresholds = .default) {
        guard isEnabled else { return }
        let installed = repository.isInstalled
        hasConfig = installed
        if !installed {
            authState = .notInstalled
            errorState = .tokenUnavailable
        }
        loadCached()
        WidgetReloader.scheduleReload()
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            await self?.refresh(thresholds: thresholds, force: true)
        }
    }

    func refresh(thresholds: UsageThresholds = .default, force: Bool = false) async {
        guard isEnabled else { return }
        guard !isLoading else { return }

        guard repository.isInstalled else {
            authState = .notInstalled
            hasConfig = false
            errorState = .tokenUnavailable
            return
        }
        hasConfig = true

        if currentSpeed == .fast, let start = fastModeStart, Date().timeIntervalSince(start) > 600 {
            currentSpeed = .normal
            fastModeStart = nil
        }

        if !force, let last = lastUpdate, Date().timeIntervalSince(last) < effectiveInterval {
            return
        }

        if !force, let retryAfter = retryAfterDate, Date() < retryAfter {
            return
        }

        await performRefresh(thresholds: thresholds)
    }

    /// Wake-from-sleep hook, matching the other stores.
    func refreshIfStale(thresholds: UsageThresholds = .default) async {
        guard lastUpdate == nil || Date().timeIntervalSince(lastUpdate!) > 120 else { return }
        await refresh(thresholds: thresholds, force: true)
    }

    func startAutoRefresh(thresholds: UsageThresholds = .default) {
        guard isEnabled else { return }
        autoRefreshTask?.cancel()
        let initialDelay = effectiveInterval
        autoRefreshTask = Task { [weak self] in
            // reloadConfig already fired the first refresh.
            try? await Task.sleep(for: .seconds(initialDelay))
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh(thresholds: thresholds)
                try? await Task.sleep(for: .seconds(self.effectiveInterval))
            }
        }
    }

    func stopAutoRefresh() {
        autoRefreshTask?.cancel()
        autoRefreshTask = nil
    }

    /// The user hit Retry, or ran `muse login`: forget the backoff and poll
    /// quickly for a while.
    func handleAuthChange() {
        refreshGeneration += 1
        retryAfterDate = nil
        consecutiveFailures = 0
        switchToFastMode()
    }

    func switchToFastMode() {
        currentSpeed = .fast
        fastModeStart = Date()
    }

    func loadCached() {
        sharedFileService.invalidateCache()
        guard let cached = sharedFileService.cachedUsage else { return }
        updateUI(from: cached.usage)
        lastUpdate = cached.fetchDate
    }

    /// The Muse half of the connection reset: forget what the app cached about
    /// the connection, keep every preference, ask the CLI again.
    func resetConnection(thresholds: UsageThresholds = .default) async -> ConnectionTestResult {
        handleAuthChange()
        errorState = .none
        lastAPIError = nil
        sharedFileService.invalidateCache()

        let result = await testConnection()
        if result.success {
            await refresh(thresholds: thresholds, force: true)
        }
        return result
    }

    func testConnection() async -> ConnectionTestResult {
        do {
            let usage = try await repository.refreshUsage()
            if let reason = usage.emptyReason, !reason.isTrackable {
                return ConnectionTestResult(success: false, message: usage.hint ?? String(localized: "muse.status.noAllowance"))
            }
            return ConnectionTestResult(success: true, message: String(localized: "muse.status.connected"))
        } catch let error as MuseCLIError {
            return ConnectionTestResult(success: false, message: Self.message(for: error))
        } catch {
            return ConnectionTestResult(success: false, message: error.localizedDescription)
        }
    }

    /// Re-renders the countdown strings without asking the CLI again.
    func refreshResetCountdown() {
        guard let usage = lastUsage else { return }
        applyWindows(from: usage)
    }

    func refreshNotificationSettings() {
        guard isEnabled else { return }
        evaluateNotifications()
    }

    func recalculatePacing() {
        guard let usage = lastUsage else { return }
        applyWindows(from: usage)
    }

    static func message(for error: MuseCLIError) -> String {
        switch error {
        case .notInstalled: return String(localized: "muse.status.notInstalled")
        case .notLoggedIn: return String(localized: "muse.status.notLoggedIn")
        case .timedOut: return String(localized: "muse.error.timedOut")
        case .launchFailed, .failed, .unreadableOutput: return String(localized: "muse.error.generic")
        }
    }

    // MARK: - Private Methods

    private func performRefresh(thresholds: UsageThresholds) async {
        let generation = refreshGeneration
        isLoading = true
        defer {
            isLoading = false
            if generation != refreshGeneration, isEnabled {
                refreshTask = Task { [weak self] in
                    await self?.refresh(thresholds: thresholds, force: true)
                }
            }
        }

        do {
            let usage = try await repository.refreshUsage()
            guard generation == refreshGeneration, isEnabled, !Task.isCancelled else { return }
            applyAnswer(usage)
        } catch let error as MuseCLIError {
            guard generation == refreshGeneration, isEnabled, !Task.isCancelled else { return }
            lastAPIError = Self.diagnostic(error.diagnosticDescription)
            switch error {
            case .notInstalled:
                authState = .notInstalled
                hasConfig = false
                errorState = .tokenUnavailable
            case .notLoggedIn:
                let wasLoggedIn = authState.isTrackable
                authState = .notLoggedIn
                errorState = .tokenUnavailable
                if wasLoggedIn { notifyLoginNeeded() }
            case .timedOut, .launchFailed, .failed, .unreadableOutput:
                backOff()
                errorState = .networkError
            }
        } catch {
            guard generation == refreshGeneration, isEnabled, !Task.isCancelled else { return }
            lastAPIError = Self.diagnostic(error.localizedDescription)
            backOff()
            errorState = .networkError
        }
    }

    private func applyAnswer(_ usage: MuseUsageResponse) {
        emptyHint = usage.allowance == nil ? usage.hint : nil
        emptyReason = usage.emptyReason
        lastAPIError = nil
        errorState = .none
        lastUpdate = Date()
        if currentSpeed == .slow { currentSpeed = .normal }
        retryAfterDate = nil
        consecutiveFailures = 0

        if let reason = usage.emptyReason {
            if reason.isTrackable {
                // A subscriber between windows: keep the last numbers, if any.
                authState = .subscribed(tier: tier)
            } else {
                authState = .untrackable(reason)
                clearNumbers()
            }
            refreshLocalActivity()
            WidgetReloader.scheduleReload()
            return
        }

        updateUI(from: usage)
        authState = .subscribed(tier: tier)
        refreshLocalActivity()
        WidgetReloader.scheduleReload()
        evaluateNotifications()
    }

    /// Reads the local token counts while there is no window to draw, and
    /// drops them as soon as there is one. An answer that lands after the
    /// provider was turned off, or after a newer refresh, writes nothing.
    private func refreshLocalActivity() {
        localActivityTask?.cancel()
        guard windows.isEmpty, let loader = localActivityLoader else {
            localActivity = nil
            return
        }
        let generation = refreshGeneration
        localActivityTask = Task { [weak self] in
            let activity = await loader()
            guard let self, !Task.isCancelled, generation == self.refreshGeneration,
                  self.isEnabled, self.windows.isEmpty else { return }
            self.localActivity = activity
        }
    }

    /// The default reader: History's Muse cache, the last 24 hours hourly
    /// and the last 7 days, so it parses only what History has not seen.
    nonisolated static let loadLocalActivity: @Sendable () async -> MuseLocalActivity? = {
        let service = SessionHistoryService(source: .muse)
        guard let daily = try? await service.loadHistory(range: .sevenDays),
              let hourly = try? await service.loadHistory(range: .twentyFourHours) else { return nil }
        return MuseLocalActivity.make(hourly: hourly, daily: daily, now: Date())
    }

    private func updateUI(from usage: MuseUsageResponse) {
        guard let allowance = usage.allowance else { return }
        lastUsage = usage
        tier = allowance.tier
        applyWindows(from: usage)
    }

    private func applyWindows(from usage: MuseUsageResponse) {
        windows = MuseWindowResolver.windows(
            in: usage,
            margin: Double(pacingMargin),
            schedule: pacingSchedule
        )
        limitReached = windows.contains { $0.utilization >= 100 }
    }

    /// The CLI failed in a way a retry may fix: slow down, with the same
    /// capped exponential schedule the HTTP providers use for a 429.
    private func backOff() {
        currentSpeed = .slow
        let result = RateLimitBackoff.nextRetryDate(
            consecutiveRateLimits: consecutiveFailures,
            serverRetryAfter: nil
        )
        consecutiveFailures = result.consecutiveRateLimits
        retryAfterDate = result.date
    }

    private func clearNumbers() {
        windows = []
        tier = nil
        limitReached = false
        lastUsage = nil
        sharedFileService.clear()
    }

    private func resetState() {
        clearNumbers()
        localActivityTask?.cancel()
        localActivity = nil
        emptyReason = nil
        emptyHint = nil
        lastUpdate = nil
        lastAPIError = nil
        errorState = .none
        hasConfig = false
        authState = repository.isInstalled ? .unknown : .notInstalled
    }

    private static func diagnostic(_ message: String) -> LastAPIError {
        LastAPIError(
            httpStatusCode: nil,
            retryAfterHeader: nil,
            endpoint: "muse usage --json",
            timestamp: Date(),
            underlyingError: message
        )
    }

    private func notifyLoginNeeded() {
        guard let toggles = notifTogglesProvider?() else { return }
        notificationService.notifyMuseLoginNeeded(toggles: toggles)
    }

    private func evaluateNotifications() {
        guard let toggles = notifTogglesProvider?() else { return }
        notificationService.evaluateMuse(windows: windows, toggles: toggles)
    }
}
