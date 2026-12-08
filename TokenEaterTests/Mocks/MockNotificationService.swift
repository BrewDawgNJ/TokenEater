import Foundation
import UserNotifications

final class MockNotificationService: NotificationServiceProtocol {
    var permissionRequested = false
    var lastEvaluation: (
        fiveHour: MetricSnapshot?,
        sevenDay: MetricSnapshot,
        sonnet: MetricSnapshot?,
        fable: MetricSnapshot?,
        sessionPacing: PacingZone?,
        weeklyPacing: PacingZone?,
        extraUsage: ExtraUsage?,
        toggles: NotificationToggles
    )?
    var lastTokenExpiredFire: NotificationToggles?
    var testedProviders: [MetricProvider?] = []
    var lastReminderSchedule: (
        sessionResetsAt: Date?,
        weeklyResetsAt: Date?,
        toggles: NotificationToggles
    )?
    var stubbedAuthStatus: UNAuthorizationStatus = .notDetermined
    var testSent = false
    var vendorHealthChecks: [(status: VendorStatus, toggles: NotificationToggles)] = []

    func setupDelegate() {}
    func requestPermission() { permissionRequested = true }
    func checkAuthorizationStatus() async -> UNAuthorizationStatus { stubbedAuthStatus }
    func sendTest(for provider: MetricProvider?) {
        testSent = true
        testedProviders.append(provider)
    }

    var testedAccounts: [AccountID] = []

    func sendTest(forClaudeAccount account: NotificationScope) {
        testSent = true
        testedAccounts.append(account.account)
    }

    func evaluate(
        fiveHour: MetricSnapshot?,
        sevenDay: MetricSnapshot,
        sonnet: MetricSnapshot?,
        fable: MetricSnapshot?,
        sessionPacing: PacingZone?,
        weeklyPacing: PacingZone?,
        extraUsage: ExtraUsage?,
        toggles: NotificationToggles
    ) {
        lastEvaluation = (fiveHour, sevenDay, sonnet, fable, sessionPacing, weeklyPacing, extraUsage, toggles)
    }

    func notifyTokenExpired(toggles: NotificationToggles) {
        lastTokenExpiredFire = toggles
    }

    var tokenAlertEpisodesEnded = 0

    func endTokenAlertEpisode() {
        tokenAlertEpisodesEnded += 1
    }

    var loginExpiredFires: [Date] = []

    func notifyLoginExpired(since expiredAt: Date, toggles: NotificationToggles) {
        loginExpiredFires.append(expiredAt)
    }

    func scheduleResetReminders(
        sessionResetsAt: Date?,
        weeklyResetsAt: Date?,
        toggles: NotificationToggles
    ) {
        lastReminderSchedule = (sessionResetsAt, weeklyResetsAt, toggles)
    }

    var codexEvaluations: [(windows: [RateWindowSnapshot], toggles: NotificationToggles)] = []
    var codexTokenExpiredFires = 0
    var codexRemindersCancelled = 0

    func evaluateCodex(windows: [RateWindowSnapshot], toggles: NotificationToggles) {
        codexEvaluations.append((windows, toggles))
    }

    func notifyCodexTokenExpired(toggles: NotificationToggles) {
        codexTokenExpiredFires += 1
    }

    func cancelCodexReminders() {
        codexRemindersCancelled += 1
    }

    var museEvaluations: [(windows: [RateWindowSnapshot], toggles: NotificationToggles)] = []
    var antigravityEvaluations: [(windows: [RateWindowSnapshot], toggles: NotificationToggles)] = []
    var museLoginNeededFires = 0
    var antigravityLoginNeededFires = 0
    var museRemindersCancelled = 0
    var antigravityRemindersCancelled = 0

    func evaluateMuse(windows: [RateWindowSnapshot], toggles: NotificationToggles) {
        museEvaluations.append((windows, toggles))
    }
    func evaluateAntigravity(windows: [RateWindowSnapshot], toggles: NotificationToggles) {
        antigravityEvaluations.append((windows, toggles))
    }

    func notifyMuseLoginNeeded(toggles: NotificationToggles) {
        museLoginNeededFires += 1
    }
    func notifyAntigravityLoginNeeded(toggles: NotificationToggles) {
        antigravityLoginNeededFires += 1
    }

    func cancelMuseReminders() {
        museRemindersCancelled += 1
    }
    func cancelAntigravityReminders() {
        antigravityRemindersCancelled += 1
    }

    func checkVendorHealth(_ status: VendorStatus, toggles: NotificationToggles) {
        vendorHealthChecks.append((status, toggles))
    }

    var purges: [(account: AccountID, includingDelivered: Bool)] = []

    func purge(account: AccountID, includingDelivered: Bool) {
        purges.append((account, includingDelivered))
    }
}
