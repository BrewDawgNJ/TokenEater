import SwiftUI

/// Antigravity counterpart of `CodexUsageStore`: owns the Antigravity usage state, drives its
/// own refresh loop and fires Antigravity notifications.
///
/// Simpler than the Codex store in one deliberate way: there is no token.
/// TokenEater asks the Antigravity CLI (`agy usage --json`), which holds and
/// refreshes its own Google login, so there is no credentials cache, no 401
/// retry and no expiry clock here. Everything else (generation counter,
/// backoff, fast mode, wake refresh) mirrors the Codex store step for step so
/// the providers behave alike.
@MainActor
final class AntigravityUsageStore: ObservableObject {

    // MARK: - Published Properties

    /// Whether the user tracks Antigravity at all. Wired from `SettingsStore` by
    /// `StatusBarController`; nothing polls or notifies while this is false.
    @Published private(set) var isEnabled: Bool = false
    @Published private(set) var authState: AntigravityAuthState = .unknown
    @Published var hasConfig = false
    @Published var isLoading = false
    @Published var errorState: AppErrorState = .none
    @Published var lastUpdate: Date?

    /// Shortest window first (a week in every answer seen so far).
    @Published private(set) var windows: [RateWindowSnapshot] = []
    @Published private(set) var limitReached: Bool = false
    /// The last payload that carried a quota.
    @Published private(set) var lastUsage: AntigravityUsageResponse?
    /// Snapshot of the most recent failure, for the diagnostic report.
    @Published private(set) var lastAPIError: LastAPIError?

    // MARK: - Public Properties

    var session: RateWindowSnapshot? { windows.first { $0.kind == .session } }
    var weekly: RateWindowSnapshot? { windows.first { $0.kind == .weekly } }

    var hasError: Bool { errorState != .none }

    var isDisconnected: Bool { errorState == .tokenUnavailable }

    /// Logged out while an older snapshot is still worth showing.
    var isAwaitingRefresh: Bool { errorState == .tokenUnavailable && lastUsage != nil }

    /// The account's tier as agy names it ("Google AI Ultra"). `agy usage`
    /// does not carry it, so it comes from `fetchTier()`, which opens and
    /// deletes an ACP session: checked at most once a day
    /// (`tierCheckInterval`), again after a sign-in change, and an hour later
    /// after a failed check. Kept between launches.
    @Published private(set) var tierName: String?

    /// The tier as the badge says it ("Ultra").
    var planLabel: String? { tierName.map(AntigravityTier.shortLabel) }

    static let tierKey = "antigravityTier"
    static let tierNextCheckKey = "antigravityTierNextCheck"
    static let tierCheckInterval: TimeInterval = 86_400
    static let tierRetryInterval: TimeInterval = 3_600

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
            return String(localized: "antigravity.status.notInstalled")
        case .unknown:
            return String(localized: "antigravity.status.checking")
        case .notLoggedIn:
            return String(localized: "antigravity.status.notLoggedIn")
        case .connected(let hasQuota):
            var status = String(localized: "antigravity.status.connected")
            if let planLabel { status += " · " + planLabel }
            if !hasQuota { status += " · " + String(localized: "antigravity.status.noQuota") }
            return status
        }
    }

    var cachedUsage: CachedAntigravityUsage? { sharedFileService.cachedUsage }

    var isInstalled: Bool { repository.isInstalled }

    // MARK: - Private Properties

    private let repository: AntigravityUsageRepositoryProtocol
    private let sharedFileService: AntigravitySharedFileServiceProtocol
    private let notificationService: NotificationServiceProtocol
    private let defaults: UserDefaults
    private var tierTask: Task<Void, Never>?

    private var refreshGeneration = 0
    private var refreshTask: Task<Void, Never>?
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
        repository: AntigravityUsageRepositoryProtocol = AntigravityUsageRepository(),
        sharedFileService: AntigravitySharedFileServiceProtocol = AntigravitySharedFileService(),
        notificationService: NotificationServiceProtocol = NotificationService(),
        defaults: UserDefaults = .standard
    ) {
        self.repository = repository
        self.sharedFileService = sharedFileService
        self.notificationService = notificationService
        self.defaults = defaults
        self.authState = repository.isInstalled ? .unknown : .notInstalled
        self.tierName = defaults.string(forKey: Self.tierKey)
    }

    // MARK: - Public Methods

    /// Turns the provider on or off at runtime. Turning it off stops polling,
    /// clears the published state and drops the widget payload and any
    /// scheduled Antigravity reminder.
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
            notificationService.cancelAntigravityReminders()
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

    /// The user hit Retry, or signed in with `agy`: forget the backoff and poll
    /// quickly for a while.
    func handleAuthChange() {
        refreshGeneration += 1
        retryAfterDate = nil
        consecutiveFailures = 0
        // Another login may have another tier: ask at the next answer.
        defaults.removeObject(forKey: Self.tierNextCheckKey)
        switchToFastMode()
    }

    func switchToFastMode() {
        currentSpeed = .fast
        fastModeStart = Date()
    }

    func loadCached() {
        sharedFileService.invalidateCache()
        guard let cached = sharedFileService.cachedUsage, cached.usage.hasQuota else { return }
        lastUsage = cached.usage
        applyWindows(from: cached.usage)
        lastUpdate = cached.fetchDate
    }

    /// The Antigravity half of the connection reset: forget what the app cached about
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
            if !usage.hasQuota {
                return ConnectionTestResult(success: true, message: String(localized: "antigravity.status.noQuota"))
            }
            return ConnectionTestResult(success: true, message: String(localized: "antigravity.status.connected"))
        } catch let error as AntigravityCLIError {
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

    static func message(for error: AntigravityCLIError) -> String {
        switch error {
        case .notInstalled: return String(localized: "antigravity.status.notInstalled")
        case .notLoggedIn: return String(localized: "antigravity.status.notLoggedIn")
        case .timedOut: return String(localized: "antigravity.error.timedOut")
        case .launchFailed, .failed, .unreadableOutput: return String(localized: "antigravity.error.generic")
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
        } catch let error as AntigravityCLIError {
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
                setTier(nil)
                defaults.removeObject(forKey: Self.tierNextCheckKey)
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

    private func applyAnswer(_ usage: AntigravityUsageResponse) {
        lastAPIError = nil
        errorState = .none
        lastUpdate = Date()
        if currentSpeed == .slow { currentSpeed = .normal }
        retryAfterDate = nil
        consecutiveFailures = 0
        authState = .connected(hasQuota: usage.hasQuota)
        checkTierIfDue()

        if usage.hasQuota {
            lastUsage = usage
            applyWindows(from: usage)
            evaluateNotifications()
        } else {
            clearNumbers()
        }
        WidgetReloader.scheduleReload()
    }

    /// Asks agy for the tier when no check is scheduled before now. One check
    /// at a time; a success schedules the next a day out, a failure an hour.
    private func checkTierIfDue(now: Date = Date()) {
        guard tierTask == nil else { return }
        if let next = defaults.object(forKey: Self.tierNextCheckKey) as? Date, next > now { return }
        defaults.set(now.addingTimeInterval(Self.tierRetryInterval), forKey: Self.tierNextCheckKey)
        tierTask = Task { [weak self] in
            guard let self else { return }
            defer { self.tierTask = nil }
            do {
                let name = try await self.repository.fetchTier()
                guard self.isEnabled, !Task.isCancelled else { return }
                self.setTier(name)
                self.defaults.set(Date().addingTimeInterval(Self.tierCheckInterval), forKey: Self.tierNextCheckKey)
            } catch AntigravityCLIError.notLoggedIn {
                guard self.isEnabled else { return }
                self.setTier(nil)
            } catch {
                // Retry scheduled above, an hour out.
            }
        }
    }

    private func setTier(_ name: String?) {
        guard name != tierName else { return }
        tierName = name
        if let name { defaults.set(name, forKey: Self.tierKey) } else { defaults.removeObject(forKey: Self.tierKey) }
    }

    private func applyWindows(from usage: AntigravityUsageResponse) {
        windows = AntigravityWindowResolver.windows(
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
        limitReached = false
        lastUsage = nil
        sharedFileService.clear()
    }

    private func resetState() {
        clearNumbers()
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
            endpoint: "agy usage --json",
            timestamp: Date(),
            underlyingError: message
        )
    }

    private func notifyLoginNeeded() {
        guard let toggles = notifTogglesProvider?() else { return }
        notificationService.notifyAntigravityLoginNeeded(toggles: toggles)
    }

    private func evaluateNotifications() {
        guard let toggles = notifTogglesProvider?() else { return }
        notificationService.evaluateAntigravity(windows: windows, toggles: toggles)
    }
}
