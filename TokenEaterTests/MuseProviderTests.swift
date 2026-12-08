import Testing
import Foundation
import UserNotifications

// MARK: - Payload decoding

@Suite("Muse usage payload")
struct MuseUsageDecodingTests {

    @Test("a subscribed answer decodes its window, week and tier")
    func subscribed() throws {
        let usage = MuseFixtures.decode(MuseFixtures.subscribedJSON)
        let allowance = try #require(usage.allowance)
        #expect(usage.schemaVersion == 1)
        #expect(usage.emptyReason == nil)
        #expect(allowance.tier == "muse_pro")
        #expect(allowance.window?.usedPercent == 42)
        #expect(allowance.window?.windowDurationMins == 300)
        #expect(allowance.window?.windowDuration == 18_000)
        #expect(allowance.weekly?.usedPercent == 18)
        #expect(allowance.window?.resetDate == MuseFixtures.now.addingTimeInterval(2 * 3600))
        #expect(allowance.observedAt == MuseFixtures.now)
    }

    @Test("the live 1.4.25 answer: a 5-hour window though it names no duration, a readable tier")
    func liveAnswer() {
        let usage = MuseFixtures.decode(MuseFixtures.liveSubscribedJSON)
        #expect(usage.allowance?.window?.windowDurationMins == 300)
        #expect(usage.allowance?.observedAtMs == 1_796_694_656_514)
        #expect(MuseTierLabel.label(for: usage.allowance?.tier) == "Power Usage")
        let windows = MuseWindowResolver.windows(in: usage, margin: 10, schedule: .rolling,
                                                 now: Date(timeIntervalSince1970: 1_796_694_656))
        #expect(windows.map(\.kind) == [.session, .weekly])
        #expect(windows.first?.pct == 1)
        // What the widget cache keeps reads back the same.
        let data = try? JSONEncoder().encode(usage)
        let again = data.flatMap { try? JSONDecoder().decode(MuseUsageResponse.self, from: $0) }
        #expect(again == usage)
    }

    @Test("the verbatim no-usage capture is a trackable empty answer")
    func noUsageYet() {
        let usage = MuseFixtures.decode(MuseFixtures.noUsageJSON)
        #expect(usage.allowance == nil)
        #expect(usage.emptyReason == .noUsageYet)
        #expect(usage.emptyReason?.isTrackable == true)
        #expect(usage.hint?.isEmpty == false)
    }

    @Test("no allowance and API-key logins are untrackable, a new reason keeps its id")
    func untrackableReasons() {
        #expect(MuseFixtures.decode(MuseFixtures.noAllowanceJSON).emptyReason == .noAllowance)
        #expect(MuseFixtures.decode(MuseFixtures.apiKeyJSON).emptyReason == .apiKey)
        #expect(MuseEmptyReason(rawReason: "quota_paused") == .other("quota_paused"))
        #expect(MuseEmptyReason.apiKey.isTrackable == false)
    }

    @Test("a malformed allowance degrades to an empty answer instead of failing")
    func malformedAllowance() {
        let usage = MuseFixtures.decode(#"{"schemaVersion":1,"allowance":"oops","reason":"server_sent_no_usage"}"#)
        #expect(usage.allowance == nil)
        #expect(usage.emptyReason == .noUsageYet)
    }

    @Test("tier ids read as short plan names")
    func tierLabels() {
        #expect(MuseTierLabel.label(for: "muse_pro") == "Pro")
        #expect(MuseTierLabel.label(for: "muse-max-plus") == "Max Plus")
        #expect(MuseTierLabel.label(for: "TEAM") == "Team")
        #expect(MuseTierLabel.label(for: "") == nil)
        #expect(MuseTierLabel.label(for: nil) == nil)
    }
}

// MARK: - CLI client

@Suite("Muse CLI client")
struct MuseCLIClientTests {

    private func output(_ code: Int32, stdout: String = "", stderr: String = "") -> MuseCLIClient.RunOutput {
        MuseCLIClient.RunOutput(exitCode: code, stdout: Data(stdout.utf8), stderr: Data(stderr.utf8))
    }

    @Test("exit 0 with JSON decodes, even after a stray notice line")
    func decodesJSON() throws {
        let usage = try MuseCLIClient.decode(output(0, stdout: MuseFixtures.subscribedJSON))
        #expect(usage.allowance?.tier == "muse_pro")
        let noisy = try MuseCLIClient.decode(output(0, stdout: "A new version is available\n" + MuseFixtures.noUsageJSON + "\n"))
        #expect(noisy.emptyReason == .noUsageYet)
    }

    @Test("the logged-out message maps to notLoggedIn")
    func notLoggedIn() {
        #expect(throws: MuseCLIError.notLoggedIn) {
            try MuseCLIClient.decode(output(1, stderr: MuseFixtures.notLoggedInStderr))
        }
    }

    @Test("another failure keeps its exit code and first line")
    func otherFailure() {
        #expect(throws: MuseCLIError.failed(exitCode: 2, message: "boom")) {
            try MuseCLIClient.decode(output(2, stderr: "boom\nmore"))
        }
    }

    @Test("exit 0 without JSON is unreadable output")
    func unreadable() {
        #expect(throws: MuseCLIError.unreadableOutput) {
            try MuseCLIClient.decode(output(0, stdout: "hello"))
        }
    }

    @Test("no executable means notInstalled, and nothing is launched")
    func notInstalled() async {
        let launched = LockedFlag()
        let client = MuseCLIClient(
            candidates: ["/nope/muse"],
            isExecutable: { _ in false },
            runner: { _, _, _ in launched.set(); return MuseCLIClient.RunOutput(exitCode: 0, stdout: Data(), stderr: Data()) }
        )
        #expect(client.executablePath == nil)
        await #expect(throws: MuseCLIError.notInstalled) { try await client.fetchUsage() }
        #expect(!launched.value)
    }

    @Test("the first installed candidate runs `usage --json`")
    func runsUsageJSON() async throws {
        let seen = LockedBox<(String, [String])>()
        let client = MuseCLIClient(
            candidates: ["/a/muse", "/b/muse"],
            isExecutable: { $0 == "/b/muse" },
            runner: { executable, arguments, _ in
                seen.set((executable, arguments))
                return MuseCLIClient.RunOutput(exitCode: 0, stdout: Data(MuseFixtures.subscribedJSON.utf8), stderr: Data())
            }
        )
        let usage = try await client.fetchUsage()
        #expect(usage.allowance != nil)
        #expect(seen.value?.0 == "/b/muse")
        #expect(seen.value?.1 == ["usage", "--json"])
    }

    @Test("a real child is reaped as soon as it exits, run after run")
    func runProcessReturnsPromptly() throws {
        // Twenty-five runs inside the time one missed exit used to cost
        // (the 20 s watchdog): `waitUntilExit` on a worker thread could
        // sleep through the exit.
        let start = Date()
        for _ in 0 ..< 25 {
            let output = try MuseCLIClient.runProcess(executable: "/bin/echo", arguments: ["{}"], timeout: 5)
            #expect(output.exitCode == 0)
            #expect(String(decoding: output.stdout, as: UTF8.self) == "{}\n")
        }
        #expect(Date().timeIntervalSince(start) < 10)
    }

    @Test("the login file path follows XDG_CONFIG_HOME")
    func authFilePath() {
        #expect(MuseCLIClient.authFilePath(home: "/Users/x", environment: [:]) == "/Users/x/.config/muse/auth.json")
        #expect(MuseCLIClient.authFilePath(home: "/Users/x", environment: ["XDG_CONFIG_HOME": "/cfg"]) == "/cfg/muse/auth.json")
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var value: Bool { lock.lock(); defer { lock.unlock() }; return flag }
    func set() { lock.lock(); flag = true; lock.unlock() }
}

private final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T?
    var value: T? { lock.lock(); defer { lock.unlock() }; return stored }
    func set(_ value: T) { lock.lock(); stored = value; lock.unlock() }
}

// MARK: - Window resolution

@Suite("Muse local activity")
struct MuseLocalActivityTests {

    @Test("sums the current hour and the four before it, and the whole week")
    func sums() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let hour = Date(timeIntervalSince1970: 1_796_644_800) // on the hour
        let now = hour.addingTimeInterval(1_800)
        func bucket(hoursAgo: Double, _ tokens: Int) -> HistoryBucket {
            var bucket = HistoryBucket.merging(.empty, .empty, date: hour.addingTimeInterval(-hoursAgo * 3_600))
            bucket.tokensByModel[.muse(model: "m")] = tokens
            return bucket
        }
        let activity = MuseLocalActivity.make(
            hourly: [bucket(hoursAgo: 0, 100), bucket(hoursAgo: 4, 10), bucket(hoursAgo: 5, 1), bucket(hoursAgo: 20, 1_000)],
            daily: [bucket(hoursAgo: 30, 5_000), bucket(hoursAgo: 60, 7_000)],
            now: now, calendar: calendar
        )
        #expect(activity.lastFiveHours == 110)
        #expect(activity.lastSevenDays == 12_000)
        #expect(activity.lastActiveHour == hour)
    }

    @Test("nothing in a day means no last active hour")
    func idle() {
        let activity = MuseLocalActivity.make(hourly: [], daily: [], now: Date())
        #expect(activity == MuseLocalActivity(lastFiveHours: 0, lastSevenDays: 0, lastActiveHour: nil))
    }
}

@Suite("Muse window resolution")
struct MuseWindowResolverTests {

    @Test("the 5-hour window and the week resolve in order, with countdowns and pacing")
    func resolves() throws {
        let windows = MuseWindowResolver.windows(in: MuseFixtures.decode(MuseFixtures.subscribedJSON), now: MuseFixtures.now)
        #expect(windows.map(\.kind) == [.session, .weekly])
        let session = try #require(windows.first)
        #expect(session.pct == 42)
        #expect(session.windowDuration == 18_000)
        #expect(session.label == "5h")
        #expect(session.pacing != nil)
        #expect(!session.isIdle)
        #expect(windows[1].windowDuration == 7 * 86_400)
    }

    @Test("over-quota percentages are kept verbatim")
    func overQuota() {
        let windows = MuseWindowResolver.windows(in: MuseFixtures.decode(MuseFixtures.overQuotaJSON), now: MuseFixtures.now)
        #expect(windows.first?.pct == 104)
        #expect(windows.first?.utilization == 104)
    }

    @Test("an unstarted window is idle, so reminders skip it")
    func idleWindow() {
        let windows = MuseWindowResolver.windows(in: MuseFixtures.decode(MuseFixtures.idleWindowJSON), now: MuseFixtures.now)
        #expect(windows.first?.isIdle == true)
        #expect(windows.last?.isIdle == false)
    }

    @Test("no allowance, no windows")
    func empty() {
        #expect(MuseWindowResolver.windows(in: MuseFixtures.decode(MuseFixtures.noUsageJSON)).isEmpty)
    }

    @Test("Muse and Codex windows built from the same numbers are identical")
    func sameSnapshotAsCodex() {
        let now = MuseFixtures.now
        let reset = now.addingTimeInterval(3600)
        let codex = CodexWindowResolver.snapshot(
            for: CodexRateWindow(usedPercent: 30, limitWindowSeconds: 18_000, resetAfterSeconds: 3600,
                                 resetAt: Int(reset.timeIntervalSince1970)),
            now: now
        )
        let muse = RateWindowSnapshot.make(kind: .session, usedPercent: 30, resetDate: reset,
                                           windowDuration: 18_000, isIdle: false, now: now)
        #expect(codex == muse)
    }
}

// MARK: - Store

@Suite("MuseUsageStore")
@MainActor
struct MuseUsageStoreTests {

    private struct SUT {
        let store: MuseUsageStore
        let repo: MockMuseUsageRepository
        let sharedFile: MockMuseSharedFileService
        let notif: MockNotificationService
    }

    private func makeSUT(
        usage: MuseUsageResponse = MuseFixtures.decode(MuseFixtures.subscribedJSON),
        error: Error? = nil,
        installed: Bool = true,
        enabled: Bool = true,
        localActivity: (@Sendable () async -> MuseLocalActivity?)? = nil
    ) async -> SUT {
        let repo = MockMuseUsageRepository()
        repo.stubbedUsage = usage
        repo.stubbedError = error
        repo.isInstalled = installed
        let sharedFile = MockMuseSharedFileService()
        let notif = MockNotificationService()
        let store = MuseUsageStore(repository: repo, sharedFileService: sharedFile, notificationService: notif,
                                   localActivityLoader: localActivity)
        store.notifTogglesProvider = { Self.toggles() }
        if enabled {
            store.setEnabled(true)
            await store.refresh(force: true)
        }
        return SUT(store: store, repo: repo, sharedFile: sharedFile, notif: notif)
    }

    nonisolated static func toggles(muse: WindowProviderNotificationToggles = .default) -> NotificationToggles {
        var toggles = NotificationToggles(
            masterEnabled: true,
            trackFiveHour: true, trackWeekly: true, trackSonnet: true, trackFable: true,
            sendRecovery: true, pacingHot: true, pacingWarning: false,
            resetReminderSession: false, resetReminderWeekly: false,
            resetReminderSessionOffsetMinutes: 15, resetReminderWeeklyOffsetMinutes: 60,
            extraCredits: true, tokenExpired: true,
            smartColorEnabled: false, smartColorProfile: .default,
            pacingMargin: 10, thresholds: .default,
            vendorDegraded: true, vendorRestored: true
        )
        toggles.muse = muse
        return toggles
    }

    @Test("nothing runs while the provider is off")
    func disabledDoesNothing() async {
        let sut = await makeSUT(enabled: false)
        await sut.store.refresh(force: true)
        #expect(sut.repo.refreshCallCount == 0)
        #expect(sut.store.windows.isEmpty)
    }

    @Test("a subscribed answer publishes windows, tier and evaluates notifications")
    func success() async {
        let sut = await makeSUT()
        #expect(sut.store.windows.map(\.kind) == [.session, .weekly])
        #expect(sut.store.session?.pct == 42)
        #expect(sut.store.planLabel == "Pro")
        #expect(sut.store.authState == .subscribed(tier: "muse_pro"))
        #expect(sut.store.errorState == .none)
        #expect(!sut.store.limitReached)
        #expect(!sut.notif.museEvaluations.isEmpty)
        #expect(sut.store.connectionStatus.contains("Pro"))
    }

    @Test("over quota flags the limit")
    func limitReached() async {
        let sut = await makeSUT(usage: MuseFixtures.decode(MuseFixtures.overQuotaJSON))
        #expect(sut.store.limitReached)
    }

    @Test("no usage yet keeps the last numbers and stays a subscriber")
    func noUsageKeepsNumbers() async {
        let sut = await makeSUT()
        sut.repo.stubbedUsage = MuseFixtures.decode(MuseFixtures.noUsageJSON)
        await sut.store.refresh(force: true)
        #expect(sut.store.session?.pct == 42)
        #expect(sut.store.emptyReason == .noUsageYet)
        #expect(sut.store.authState.isTrackable)
        #expect(sut.store.errorState == .none)
    }

    @Test("with no window at all, Muse's local token counts are published")
    func localActivityWhenNoWindow() async {
        let activity = MuseLocalActivity(lastFiveHours: 1_200, lastSevenDays: 9_000, lastActiveHour: nil)
        let sut = await makeSUT(usage: MuseFixtures.decode(MuseFixtures.noUsageJSON), localActivity: { activity })
        await waitFor { sut.store.localActivity != nil }
        #expect(sut.store.localActivity == activity)
        #expect(sut.store.windows.isEmpty)
        #expect(sut.store.errorState == .none)
    }

    @Test("a window replaces the local counts, and turning Muse off drops them")
    func localActivityYieldsToWindows() async {
        let activity = MuseLocalActivity(lastFiveHours: 1, lastSevenDays: 2, lastActiveHour: nil)
        let sut = await makeSUT(usage: MuseFixtures.decode(MuseFixtures.noUsageJSON), localActivity: { activity })
        await waitFor { sut.store.localActivity != nil }
        sut.repo.stubbedUsage = MuseFixtures.decode(MuseFixtures.subscribedJSON)
        await sut.store.refresh(force: true)
        #expect(sut.store.localActivity == nil)
        #expect(!sut.store.windows.isEmpty)

        let off = await makeSUT(usage: MuseFixtures.decode(MuseFixtures.noUsageJSON), localActivity: { activity })
        await waitFor { off.store.localActivity != nil }
        off.store.setEnabled(false)
        #expect(off.store.localActivity == nil)
    }

    private func waitFor(_ condition: () -> Bool) async {
        for _ in 0 ..< 400 where !condition() {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("an API-key login clears the numbers and says why")
    func apiKeyClears() async {
        let sut = await makeSUT()
        sut.repo.stubbedUsage = MuseFixtures.decode(MuseFixtures.apiKeyJSON)
        await sut.store.refresh(force: true)
        #expect(sut.store.windows.isEmpty)
        #expect(sut.store.authState == .untrackable(.apiKey))
        #expect(sut.sharedFile.clearCallCount >= 1)
    }

    @Test("logging out after being subscribed asks for a login once")
    func loggedOut() async {
        let sut = await makeSUT()
        sut.repo.stubbedError = MuseCLIError.notLoggedIn
        await sut.store.refresh(force: true)
        #expect(sut.store.authState == .notLoggedIn)
        #expect(sut.store.errorState == .tokenUnavailable)
        #expect(sut.store.isAwaitingRefresh)
        #expect(sut.notif.museLoginNeededFires == 1)
        await sut.store.refresh(force: true)
        #expect(sut.notif.museLoginNeededFires == 1)
    }

    @Test("a failing CLI backs off instead of hammering it")
    func backsOff() async {
        let sut = await makeSUT(error: MuseCLIError.timedOut)
        #expect(sut.store.errorState == .networkError)
        #expect(sut.store.currentSpeed == .slow)
        #expect(sut.store.retryAfterDate != nil)
        #expect(sut.store.lastAPIError?.endpoint == "muse usage --json")
    }

    @Test("not installed is reported without running anything")
    func notInstalled() async {
        let sut = await makeSUT(installed: false)
        #expect(sut.repo.refreshCallCount == 0)
        #expect(sut.store.authState == .notInstalled)
        #expect(sut.store.errorState == .tokenUnavailable)
    }

    @Test("turning it off clears the state, the widget payload and any reminder")
    func disablingClears() async {
        let sut = await makeSUT()
        sut.store.setEnabled(false)
        #expect(sut.store.windows.isEmpty)
        #expect(sut.store.lastUsage == nil)
        #expect(sut.sharedFile.updateEnabledCalls.last == false)
        #expect(sut.notif.museRemindersCancelled == 1)
    }

    @Test("Check reports an API-key login as a failure with Muse's own hint")
    func testConnectionUntrackable() async {
        let sut = await makeSUT()
        sut.repo.stubbedUsage = MuseFixtures.decode(MuseFixtures.apiKeyJSON)
        let result = await sut.store.testConnection()
        #expect(!result.success)
        #expect(result.message == "usage is not available for API-key logins")
    }
}

// MARK: - Repository

@Suite("MuseUsageRepository")
struct MuseUsageRepositoryTests {

    @Test("only an answer with an allowance is written for the widget")
    func writesOnlyAllowance() async throws {
        let client = MockMuseCLIClient()
        let file = MockMuseSharedFileService()
        let repo = MuseUsageRepository(client: client, sharedFileService: file)

        _ = try await repo.refreshUsage()
        #expect(file.updateAfterSyncCallCount == 1)

        client.stubbedUsage = MuseFixtures.decode(MuseFixtures.noUsageJSON)
        _ = try await repo.refreshUsage()
        #expect(file.updateAfterSyncCallCount == 1)
        #expect(file.cachedUsage?.usage.allowance != nil)
    }

    @Test("installed follows the client's executable")
    func installed() {
        let client = MockMuseCLIClient()
        client.executablePath = nil
        #expect(!MuseUsageRepository(client: client, sharedFileService: MockMuseSharedFileService()).isInstalled)
    }
}

// MARK: - Notifications

@Suite("Muse notifications")
struct MuseNotificationTests {

    private func makeSUT() -> (NotificationService, MockNotificationCenter, MockNotificationStateStore) {
        let center = MockNotificationCenter()
        let state = MockNotificationStateStore()
        return (NotificationService(center: center, stateStore: state), center, state)
    }

    private func window(_ kind: RateWindowKind, pct: Int, resetIn: TimeInterval = 3_600) -> RateWindowSnapshot {
        RateWindowSnapshot(
            kind: kind, pct: pct, utilization: Double(pct),
            resetDate: Date().addingTimeInterval(resetIn),
            windowDuration: kind == .session ? 18_000 : 604_800,
            isIdle: false, relativeReset: "1h00", absoluteReset: "20:30", pacing: nil
        )
    }

    @Test("Muse escalations post under Muse's own identifiers, subtitled Meta")
    func escalation() {
        let (service, center, state) = makeSUT()
        state.levels["lastLevel_museWeekly"] = UsageLevel.green.rawValue

        service.evaluateMuse(windows: [window(.weekly, pct: 96)], toggles: MuseUsageStoreTests.toggles())

        #expect(center.addedIDs.contains("escalation_museWeekly"))
        #expect(!center.addedIDs.contains { $0.contains("codex") })
        #expect(center.content(for: "escalation_museWeekly")?.subtitle == "Meta")
    }

    @Test("the Muse sub-switch silences Muse and drops its reminders, not Codex's")
    func subSwitch() {
        let (service, center, _) = makeSUT()
        var muse = WindowProviderNotificationToggles.default
        muse.enabled = false

        service.evaluateMuse(windows: [window(.weekly, pct: 96)], toggles: MuseUsageStoreTests.toggles(muse: muse))

        #expect(center.addedIDs.isEmpty)
        #expect(center.removedIDs.contains("reminder_muse_weekly"))
        #expect(!center.removedIDs.contains("reminder_codex_weekly"))
    }

    @Test("a reset reminder is scheduled under Muse's identifier")
    func reminder() {
        let (service, center, _) = makeSUT()
        var muse = WindowProviderNotificationToggles.default
        muse.resetReminderSession = true

        service.evaluateMuse(windows: [window(.session, pct: 40, resetIn: 7_200)], toggles: MuseUsageStoreTests.toggles(muse: muse))

        #expect(center.addedIDs.contains("reminder_muse_session"))
    }

    @Test("the login alert follows its own switch")
    func loginNeeded() {
        let (service, center, _) = makeSUT()
        var muse = WindowProviderNotificationToggles.default
        muse.tokenExpired = false
        service.notifyMuseLoginNeeded(toggles: MuseUsageStoreTests.toggles(muse: muse))
        #expect(center.addedIDs.isEmpty)

        muse.tokenExpired = true
        service.notifyMuseLoginNeeded(toggles: MuseUsageStoreTests.toggles(muse: muse))
        #expect(center.addedIDs == ["muse_login_needed"])
    }
}

// MARK: - Provider vocabulary, layouts, history

@Suite("Muse provider model")
struct MuseProviderModelTests {

    @Test("Muse is a window-based provider named Meta, with its own mode")
    func names() {
        #expect(MetricProvider.muse.displayName == "Meta")
        #expect(MetricProvider.muse.toolName == "Muse")
        #expect(MetricProvider.muse.isWindowBased)
        #expect(!MetricProvider.claude.isWindowBased)
        #expect(ProviderMode(provider: .muse) == .muse)
        #expect(ProviderMode.muse.storageSuffix == ".muse")
        #expect(ProviderMode.muse.shows(.muse) && !ProviderMode.muse.shows(.codex))
    }

    @Test("every Muse kind maps back to Muse and its window")
    func kinds() {
        for kind in [MenuBarSegmentKind.museSession, .museWeekly, .museSessionPacing, .museWeeklyPacing] {
            #expect(kind.provider == .muse)
            #expect(kind.isPresenceGated)
        }
        #expect(MenuBarSegmentKind.museWeeklyPacing.windowKind == .weekly)
        #expect(MenuBarSegmentKind.windowUsage(.muse, .session) == .museSession)
        #expect(PopoverElementKind.windowPacing(.muse, .weekly) == .museWeeklyPacing)
        #expect(PopoverElementKind.museSession.family == .usage)
        #expect(PopoverElementKind.museSessionPacing.family == .pacing)
        #expect(PopoverElementKind.windowUsage(.claude, .session) == nil)
    }

    @Test("a first enable adds a Muse section once, and leaves a layout that has one alone")
    func addingSection() {
        let base = PopoverBuiltinTemplate.sideBySide.composition
        let added = base.addingProviderSection(.muse)
        #expect(added.elements.filter { $0.kind.provider == .muse }.map(\.kind) == [.museSession, .museWeekly])
        #expect(added.addingProviderSection(.muse).elements.count == added.elements.count)
        // The Muse cells come right after the last provider cell, before the
        // timestamp and buttons.
        let lastMuse = added.elements.lastIndex { $0.kind.provider == .muse }!
        #expect(added.elements[lastMuse + 1].kind == .timestamp)
        #expect(base.addingProviderSection(.claude).elements.count == base.elements.count)

        let bar = MenuBarComposition.default.addingProviderSegments(.muse)
        #expect(bar.segments.filter { $0.kind.provider == .muse }.map(\.kind) == [.museSession])
        #expect(bar.addingProviderSegments(.muse).segments.count == bar.segments.count)
    }

    @Test("Codex cells map kind for kind onto Muse")
    func mapping() {
        let mapped = PopoverBuiltinTemplate.sideBySide.composition.mappingWindowCells(from: .codex, to: .muse)
        #expect(!mapped.elements.contains { $0.kind.provider == .codex })
        #expect(mapped.elements.filter { $0.kind.provider == .muse }.map(\.kind)
                == [.museSession, .museWeekly, .museSessionPacing])
    }

    @Test("the renderer resolves Muse segments from Muse's own data")
    func rendererLookup() {
        var data = MenuBarRenderer.RenderData(
            composition: MenuBarComposition(segments: []),
            fiveHourPct: 0, sevenDayPct: 0, sonnetPct: 0,
            weeklyPacingDelta: 0, weeklyPacingZone: .onTrack, hasWeeklyPacing: false,
            sessionPacingDelta: 0, sessionPacingZone: .onTrack, hasSessionPacing: false,
            fablePacingDelta: 0, fablePacingZone: .onTrack, hasFablePacing: false,
            hasConfig: true, hasError: false, isAwaitingRefresh: false,
            themeColors: .default, thresholds: .default, menuBarMonochrome: false,
            fiveHourReset: "", fiveHourResetAbsolute: "",
            fiveHourResetDate: nil, sevenDayResetDate: nil, sonnetResetDate: nil,
            hasFiveHourBucket: true,
            resetTextColorHex: "", sessionPeriodColorHex: "",
            smartResetColor: false, smartColorProfile: .balanced, pacingMargin: 10,
            fablePct: 0, hasFable: false, fableResetDate: nil,
            outageActive: false, outageHealth: .healthy, nextPollSeconds: nil,
            extraCreditsPct: 0, hasExtraCredits: false, extraCreditsUncappedSpend: nil,
            extraCreditsUncappedHasSpend: false,
            codexSession: nil, codexWeekly: nil,
            visibleProviders: [.claude, .codex, .muse]
        )
        let window = MenuBarRenderer.CodexSegmentData(pct: 33, resetDate: nil, windowDuration: 18_000,
                                                      hasPacing: false, pacingZone: .onTrack, pacingDelta: 0)
        data.museSession = window
        #expect(data.windowSegment(for: .museSession) == window)
        #expect(data.windowSegment(for: .codexSession) == nil)
        #expect(data.windowSegment(for: .museWeekly) == nil)
    }

    @Test("Muse models in History are their own provider, with readable names")
    func historyKinds() {
        let kind = ModelKind.muse(model: "muse-wonder-1.0")
        #expect(kind.provider == .muse)
        #expect(kind.isDiscovered && !kind.isCodex)
        #expect(kind.family.provider == .muse)
        #expect(kind.displayName == "Muse Wonder 1.0")
        #expect(ModelKind.codex(model: "gpt-5").provider == .codex)
        #expect(ModelKind.opus55.provider == .claude)
    }

    @Test("History in Muse mode keeps only Muse's models")
    func historyGate() {
        let bucket = HistoryBucket(
            date: Date(),
            tokensByModel: [.opus55: 10, .codex(model: "gpt-5"): 20, .muse(model: "muse-wonder-1.0"): 30],
            tokensByProject: [:], sessionsCount: 1,
            inputTokens: 0, outputTokens: 0, cacheReadTokens: 0, cacheCreateTokens: 0
        )
        let gated = HistoryStore.gate([bucket], to: .muse)
        #expect(gated.first?.tokensByModel.keys.map(\.provider) == [.muse])
        #expect(HistoryStore.gate([bucket], to: .codex).first?.tokensByModel.count == 1)
    }

    @Test("capabilities name Muse explicitly rather than inheriting Codex's")
    func capabilities() {
        #expect(ProviderCapability.agentWatchers.support(for: .muse) == .none)
        #expect(ProviderCapability.usageWindows.support(for: .muse) == .full)
        #expect(ProviderCapability.widgets.support(for: .muse)
                == .partial(String(localized: "capability.widgets.muse")))
        #expect(ProviderMode.muse.unavailableCapabilities.contains(.agentWatchers))
    }

    @Test("Muse's section and the Muse surfaces of the notification service exist")
    func sectionsAndToggles() {
        #expect(HomeSection(provider: .muse) == .muse)
        #expect(HomeSection(provider: .claude) == nil)
        #expect(HomeSection.muse.provider == .muse)
        var toggles = MuseUsageStoreTests.toggles()
        toggles.muse.trackWeekly = false
        #expect(toggles.windowToggles(for: .muse)?.trackWeekly == false)
        #expect(toggles.windowToggles(for: .codex)?.trackWeekly == true)
        #expect(toggles.windowToggles(for: .claude) == nil)
    }
}

// MARK: - History

@Suite("Muse history parser")
struct MuseHistoryParserTests {

    /// Shape of Muse 1.4.25 session records (ids replaced, content dropped):
    /// a metadata line naming the workspace, an attribution line that repeats
    /// the call's numbers (and must not be counted twice), the call itself.
    private static func log(at micros: Int64 = 1_796_089_202_776_821,
                            model: String = "muse-wonder-1.0",
                            input: Int = 41_040, output: Int = 209,
                            cacheRead: Int = 0, cached: Int = 0, cacheWrite: Int = 0) -> String {
        """
        {"schema_version":1,"record_type":"event","payload_type":"runtime.session.metadata","payload":{"workspace_root":"/Users/x/devel/app"}}
        {"schema_version":1,"recorded_at":\(micros - 16_000),"record_type":"event","payload":{"kind":"run","event":{"kind":"goal_usage_attribution","record":{"quantity":{"unit":"tokens","input_tokens":\(input),"output_tokens":\(output)}}}}}
        {"schema_version":1,"recorded_at":\(micros),"record_type":"event","payload":{"kind":"run","event":{"kind":"model_completed","usage":{"input_tokens":\(input),"output_tokens":\(output),"cached_tokens":\(cached),"cache_write_tokens":\(cacheWrite),"cache_read_tokens":\(cacheRead),"reasoning_tokens":82},"model":"\(model)"}}}
        """
    }

    private let sessionPath = "/Users/x/.local/share/muse/sessions/2026/11/30/01a22f37-aaaa/session.jsonl"

    @Test("one call counts once, under its model and workspace, as one session")
    func countsOnce() throws {
        let entry = try MuseHistoryParser.parse(Self.log(), path: sessionPath, mtime: Date())
        let bucket = try #require(entry.buckets.first)
        #expect(entry.buckets.count == 1)
        #expect(bucket.tokensByModel == [.muse(model: "muse-wonder-1.0"): 41_249])
        #expect(bucket.tokensByProject == ["/Users/x/devel/app": 41_249])
        #expect(bucket.inputTokens == 41_040)
        #expect(bucket.outputTokens == 209)
        #expect(bucket.sessionsCount == 1)
        #expect(entry.sessionIds == ["01a22f37-aaaa"])
    }

    @Test("cache reads inside the input are split out; ones that cannot fit are taken as beside it")
    func cacheConvention() throws {
        let inside = try MuseHistoryParser.parse(Self.log(input: 1000, output: 10, cacheRead: 600, cacheWrite: 100),
                                                 path: sessionPath, mtime: Date()).buckets.first
        #expect(inside?.inputTokens == 300)
        #expect(inside?.cacheReadTokens == 600)
        #expect(inside?.cacheCreateTokens == 100)
        #expect(inside?.totalActive == 300 + 100 + 10)

        let beside = try MuseHistoryParser.parse(Self.log(input: 100, output: 10, cached: 500),
                                                 path: sessionPath, mtime: Date()).buckets.first
        #expect(beside?.inputTokens == 100)
        #expect(beside?.cacheReadTokens == 500)
    }

    @Test("a sub-agent's log is summed but is not another session")
    func subagent() throws {
        let path = "/Users/x/.local/share/muse/sessions/2026/11/30/01a22f37-aaaa/subagent/01a22f74-bbbb/session.jsonl"
        let entry = try MuseHistoryParser.parse(Self.log(model: "muse-spark-1.3", input: 4065, output: 489),
                                                path: path, mtime: Date())
        #expect(entry.buckets.first?.tokensByModel == [.muse(model: "muse-spark-1.3"): 4554])
        #expect(entry.buckets.first?.sessionsCount == 0)
        #expect(entry.sessionIds.isEmpty)
    }

    @Test("a log without calls yields nothing, and garbage lines are skipped")
    func empty() throws {
        let entry = try MuseHistoryParser.parse("not json\n{\"kind\":\"model_completed\"}\n", path: sessionPath, mtime: Date())
        #expect(entry.buckets.isEmpty)
    }

    @Test("the sessions folder follows XDG_DATA_HOME")
    func sessionsRoot() {
        #expect(SessionHistoryService.museSessionsURL(environment: ["XDG_DATA_HOME": "/data"]).path == "/data/muse/sessions")
        #expect(SessionHistoryService.museSessionsURL(environment: [:]).path.hasSuffix("/.local/share/muse/sessions"))
    }

    @Test("the Muse history leg reads session logs from disk")
    func serviceReadsDisk() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("muse-history-\(UUID().uuidString)")
        let dir = root.appendingPathComponent("2026/12/07/01a2-cccc")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Int64(Date().timeIntervalSince1970 * 1_000_000)
        try Self.log(at: now, input: 500, output: 50).write(to: dir.appendingPathComponent("session.jsonl"), atomically: true, encoding: .utf8)

        let service = SessionHistoryService(source: .muse, rootURL: root,
                                            cacheURL: root.appendingPathComponent("cache.json"))
        let buckets = try await service.loadHistory(range: .twentyFourHours)
        #expect(buckets.reduce(0) { $0 + $1.totalActive } == 550)
        #expect(buckets.flatMap(\.tokensByModel.keys).allSatisfy { $0.provider == .muse })
    }
}
