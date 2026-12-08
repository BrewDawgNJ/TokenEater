import Foundation
import Testing

// MARK: - Payload

@Suite("Antigravity usage payload")
struct AntigravityUsagePayloadTests {

    @Test("the verbatim capture decodes its group, weekly bucket and reset")
    func capture() {
        let usage = AntigravityFixtures.decode(AntigravityFixtures.subscribedJSON)
        #expect(usage.isSuccess)
        #expect(usage.hasQuota)
        #expect(usage.groups.map(\.name) == ["Gemini Models"])
        let bucket = usage.groups.first?.buckets.first
        #expect(bucket?.window == "weekly")
        #expect(bucket?.windowDuration == 604_800.0)
        #expect(bucket?.usedPercent == 1.1)
        #expect(bucket?.resetDate == AntigravityFixtures.resetDate)
    }

    @Test("what the widget cache keeps reads back the same")
    func roundTrip() throws {
        let usage = AntigravityFixtures.decode(AntigravityFixtures.twoGroupsJSON)
        let again = try JSONDecoder().decode(AntigravityUsageResponse.self, from: JSONEncoder().encode(usage))
        #expect(again == usage)
    }

    @Test("no group is no quota; a malformed bucket drops alone")
    func tolerant() {
        #expect(!AntigravityFixtures.decode(AntigravityFixtures.noQuotaJSON).hasQuota)
        let json = """
        {"status":"SUCCESS","command":{"data":{"groups":[{"name":"G","buckets":[42,{"window":"weekly","remaining_fraction":0.5}]}]}}}
        """
        let usage = AntigravityFixtures.decode(json)
        #expect(usage.groups.first?.buckets.count == 1)
        #expect(usage.groups.first?.buckets.first?.usedPercent == 50)
        #expect(usage.groups.first?.buckets.first?.resetDate == nil)
    }

    @Test("fractions outside 0...1 are clamped, an unknown window has no length")
    func edges() {
        #expect(AntigravityQuotaBucket(window: "weekly", remainingFraction: 1.2, resetTime: nil).usedPercent == 0)
        #expect(AntigravityQuotaBucket(window: "weekly", remainingFraction: -0.1, resetTime: nil).usedPercent == 100)
        #expect(AntigravityQuotaBucket(window: "quarterly", remainingFraction: 1, resetTime: nil).windowDuration == nil)
        #expect(AntigravityQuotaBucket(window: "daily", remainingFraction: 1, resetTime: nil).windowDuration == 86_400)
    }
}

// MARK: - CLI client

@Suite("Antigravity CLI client")
struct AntigravityCLIClientTests {

    private func output(_ stdout: String, stderr: String = "", exit: Int32 = 0) -> AntigravityCLIClient.RunOutput {
        AntigravityCLIClient.RunOutput(exitCode: exit, stdout: Data(stdout.utf8), stderr: Data(stderr.utf8))
    }

    @Test("exit 0 with JSON decodes")
    func decodes() throws {
        let usage = try AntigravityCLIClient.decode(output(AntigravityFixtures.subscribedJSON))
        #expect(usage.hasQuota)
    }

    @Test("the sign-in message maps to notLoggedIn, on stdout as agy prints it")
    func notSignedIn() {
        #expect(throws: AntigravityCLIError.notLoggedIn) {
            try AntigravityCLIClient.decode(output(AntigravityFixtures.notSignedInStdout, exit: 1))
        }
    }

    @Test("another failure keeps its exit code; a non-SUCCESS status fails; no JSON is unreadable")
    func failures() {
        #expect(throws: AntigravityCLIError.failed(exitCode: 2, message: "boom")) {
            try AntigravityCLIClient.decode(output("", stderr: "boom\n", exit: 2))
        }
        #expect(throws: AntigravityCLIError.failed(exitCode: 0, message: "ERROR")) {
            try AntigravityCLIClient.decode(output(#"{"status":"ERROR","command":{"data":{"groups":[]}}}"#))
        }
        #expect(throws: AntigravityCLIError.unreadableOutput) {
            try AntigravityCLIClient.decode(output("Gemini Models\tWeekly\t99%\n"))
        }
    }

    @Test("no executable means notInstalled, and nothing is launched")
    func notInstalled() async {
        let launched = LockedCount()
        let client = AntigravityCLIClient(candidates: ["/a/agy"], isExecutable: { _ in false },
                                          runner: { _, _, _ in launched.bump(); throw AntigravityCLIError.timedOut })
        await #expect(throws: AntigravityCLIError.notInstalled) { try await client.fetchUsage() }
        #expect(launched.value == 0)
    }

    @Test("it runs `usage --json` with agy's log file sent to /dev/null, before the subcommand")
    func arguments() async throws {
        let seen = LockedArgs()
        let client = AntigravityCLIClient(
            candidates: ["/a/agy", "/b/agy"],
            isExecutable: { $0 == "/b/agy" },
            runner: { executable, arguments, _ in
                seen.set(executable, arguments)
                return AntigravityCLIClient.RunOutput(exitCode: 0, stdout: Data(AntigravityFixtures.subscribedJSON.utf8), stderr: Data())
            }
        )
        _ = try await client.fetchUsage()
        #expect(seen.executable == "/b/agy")
        #expect(seen.arguments == ["--log-file", "/dev/null", "usage", "--json"])
    }

    @Test("it turns agy's self-update off with the exact value agy honours, `true`")
    func autoUpdateOff() {
        #expect(AntigravityCLIClient.environment == ["AGY_CLI_DISABLE_AUTO_UPDATE": "true"])
    }

    @Test("the login file is checked under ~/.gemini, by path only")
    func authFile() {
        #expect(AntigravityCLIClient.authFilePath(home: "/Users/x") == "/Users/x/.gemini/jetski-standalone-oauth-token")
        #expect(AntigravityCLIClient.defaultCandidates(home: "/Users/x").last == "/Users/x/.local/bin/agy")
    }

    @Test("the shared runner returns what a real child printed")
    func realProcess() throws {
        let out = try AntigravityCLIClient.runProcess(executable: "/bin/echo", arguments: ["{}"], timeout: 5)
        #expect(out.exitCode == 0)
        #expect(String(decoding: out.stdout, as: UTF8.self) == "{}\n")
    }
}

private final class LockedCount: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
    func bump() { lock.lock(); count += 1; lock.unlock() }
}

private final class LockedArgs: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: (String, [String])?
    var executable: String? { lock.lock(); defer { lock.unlock() }; return stored?.0 }
    var arguments: [String]? { lock.lock(); defer { lock.unlock() }; return stored?.1 }
    func set(_ executable: String, _ arguments: [String]) { lock.lock(); stored = (executable, arguments); lock.unlock() }
}

// MARK: - Windows

@Suite("Antigravity window resolution")
struct AntigravityWindowTests {

    @Test("the capture is one weekly window, paced, with its countdown")
    func weekly() {
        let windows = AntigravityWindowResolver.windows(
            in: AntigravityFixtures.decode(AntigravityFixtures.subscribedJSON),
            now: AntigravityFixtures.now
        )
        #expect(windows.map(\.kind) == [.weekly])
        #expect(windows.first?.pct == 1)
        #expect(windows.first?.windowDuration == 604_800)
        #expect(windows.first?.pacing != nil)
        #expect(windows.first?.isIdle == false)
    }

    @Test("every bucket becomes a window; of two groups' weeks, the one closer to its limit is drawn")
    func groups() {
        let windows = AntigravityWindowResolver.windows(
            in: AntigravityFixtures.decode(AntigravityFixtures.twoGroupsJSON),
            now: AntigravityFixtures.now
        )
        // Weekly first; the daily and the unknown-length window are `.other`.
        #expect(windows.filter { $0.kind == .weekly }.count == 1)
        // "Other Models" has 10% left, Gemini 75%: the busier week wins.
        #expect(windows.first { $0.kind == .weekly }?.pct == 90)
        #expect(windows.contains { $0.kind == .other && $0.windowDuration == 86_400 && $0.pct == 50 })
        #expect(windows.contains { $0.kind == .other && $0.windowDuration == 0 })
        #expect(Set(windows.map(\.id)).count == windows.count)
    }
}

@Suite("Antigravity 1.5.26 answer")
struct AntigravityFiveHourTests {

    @Test("the live 1.5.26 answer: a 5-hour and a weekly window, the unused group's epoch resets ignored")
    func live() {
        let usage = AntigravityFixtures.decode(AntigravityFixtures.fiveHourAndSecondGroupJSON)
        #expect(usage.groups.map(\.name) == ["Gemini Models", "Claude and GPT models"])
        let unused = usage.groups[1].buckets
        #expect(unused.allSatisfy { $0.resetDate == nil })
        #expect(unused.map(\.window) == ["weekly", "5h"])

        let now = ISO8601DateFormatter().date(from: "2026-12-08T04:11:00Z")!
        let windows = AntigravityWindowResolver.windows(in: usage, now: now)
        #expect(windows.map(\.kind) == [.session, .weekly])
        #expect(windows.first?.windowDuration == 18_000.0)
        #expect(windows.first?.pct == 2)
        // Gemini's limits, with their reset times, not the unused group's.
        #expect(windows.allSatisfy { $0.resetDate != nil })
    }

    @Test("on equal use the window with a reset time is drawn")
    func tie() {
        let reset = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3_600))
        let usage = AntigravityUsageResponse(groups: [
            AntigravityQuotaGroup(name: "Unused", buckets: [
                AntigravityQuotaBucket(window: "5h", remainingFraction: 1, resetTime: "1970-01-01T00:00:00Z"),
            ]),
            AntigravityQuotaGroup(name: "Gemini Models", buckets: [
                AntigravityQuotaBucket(window: "5h", remainingFraction: 1, resetTime: reset),
            ]),
        ])
        #expect(AntigravityWindowResolver.windows(in: usage).first?.resetDate != nil)
    }
}

// MARK: - Store

@Suite("AntigravityUsageStore")
@MainActor
struct AntigravityUsageStoreTests {

    private struct SUT {
        let store: AntigravityUsageStore
        let repo: MockAntigravityUsageRepository
        let sharedFile: MockAntigravitySharedFileService
        let notif: MockNotificationService
    }

    private func makeSUT(
        usage: AntigravityUsageResponse = AntigravityFixtures.decode(AntigravityFixtures.subscribedJSON),
        error: Error? = nil,
        installed: Bool = true,
        enabled: Bool = true
    ) async -> SUT {
        let repo = MockAntigravityUsageRepository()
        repo.stubbedUsage = usage
        repo.stubbedError = error
        repo.isInstalled = installed
        let sharedFile = MockAntigravitySharedFileService()
        let notif = MockNotificationService()
        let store = AntigravityUsageStore(repository: repo, sharedFileService: sharedFile, notificationService: notif,
                                          defaults: Self.freshDefaults())
        store.notifTogglesProvider = { Self.toggles() }
        if enabled {
            store.setEnabled(true)
            await store.refresh(force: true)
        }
        return SUT(store: store, repo: repo, sharedFile: sharedFile, notif: notif)
    }

    /// A defaults domain of the test's own, so a tier checked in one test is
    /// never scheduled away in the next.
    nonisolated static func freshDefaults() -> UserDefaults {
        let name = "AntigravityUsageStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    nonisolated static func toggles(antigravity: WindowProviderNotificationToggles = .default) -> NotificationToggles {
        var toggles = MuseUsageStoreTests.toggles()
        toggles.antigravity = antigravity
        return toggles
    }

    @Test("nothing runs while the provider is off")
    func off() async {
        let sut = await makeSUT(enabled: false)
        await sut.store.refresh(force: true)
        #expect(sut.repo.refreshCallCount == 0)
        #expect(sut.store.windows.isEmpty)
    }

    @Test("an answer with a quota publishes its windows and evaluates notifications")
    func quota() async {
        let sut = await makeSUT()
        #expect(sut.store.weekly?.pct == 1)
        #expect(sut.store.authState == .connected(hasQuota: true))
        #expect(sut.store.errorState == .none)
        #expect(sut.store.planLabel == nil)
        #expect(sut.notif.antigravityEvaluations.count == 1)
    }

    @Test("nothing left flags the limit")
    func exhausted() async {
        let sut = await makeSUT(usage: AntigravityFixtures.decode(AntigravityFixtures.exhaustedJSON))
        #expect(sut.store.limitReached)
    }

    @Test("no quota reported clears the numbers and says so")
    func noQuota() async {
        let sut = await makeSUT()
        sut.repo.stubbedUsage = AntigravityFixtures.decode(AntigravityFixtures.noQuotaJSON)
        await sut.store.refresh(force: true)
        #expect(sut.store.windows.isEmpty)
        #expect(sut.store.authState == .connected(hasQuota: false))
        #expect(sut.sharedFile.clearCallCount >= 1)
    }

    @Test("signing out after being connected asks for a sign-in once")
    func signedOut() async {
        let sut = await makeSUT()
        sut.repo.stubbedError = AntigravityCLIError.notLoggedIn
        await sut.store.refresh(force: true)
        await sut.store.refresh(force: true)
        #expect(sut.store.authState == .notLoggedIn)
        #expect(sut.store.errorState == .tokenUnavailable)
        #expect(sut.notif.antigravityLoginNeededFires == 1)
    }

    @Test("a failing CLI backs off instead of hammering it")
    func backoff() async {
        let sut = await makeSUT(error: AntigravityCLIError.timedOut)
        #expect(sut.store.errorState == .networkError)
        #expect(sut.store.currentSpeed == .slow)
        #expect(sut.store.retryAfterDate != nil)
    }

    @Test("not installed is reported without running anything")
    func notInstalled() async {
        let sut = await makeSUT(installed: false)
        #expect(sut.repo.refreshCallCount == 0)
        #expect(sut.store.authState == .notInstalled)
    }

    @Test("turning it off clears the state, the widget payload and any reminder")
    func disable() async {
        let sut = await makeSUT()
        sut.store.setEnabled(false)
        #expect(sut.store.windows.isEmpty)
        #expect(sut.sharedFile.clearCallCount >= 1)
        #expect(sut.notif.antigravityRemindersCancelled == 1)
    }
}

// MARK: - Repository

@Suite("AntigravityUsageRepository")
struct AntigravityRepositoryTests {

    @Test("only an answer with a quota is written for the widget")
    func writesQuotaOnly() async throws {
        let client = MockAntigravityCLIClient()
        let shared = MockAntigravitySharedFileService()
        let repo = AntigravityUsageRepository(client: client, sharedFileService: shared)

        client.stubbedUsage = AntigravityFixtures.decode(AntigravityFixtures.noQuotaJSON)
        _ = try await repo.refreshUsage()
        #expect(shared.updateAfterSyncCallCount == 0)

        client.stubbedUsage = AntigravityFixtures.decode(AntigravityFixtures.subscribedJSON)
        _ = try await repo.refreshUsage()
        #expect(shared.updateAfterSyncCallCount == 1)
        #expect(shared.cachedUsage?.usage.hasQuota == true)
    }
}

// MARK: - Notifications

@Suite("Antigravity notifications")
struct AntigravityNotificationTests {

    private func makeSUT() -> (NotificationService, MockNotificationCenter, MockNotificationStateStore) {
        let center = MockNotificationCenter()
        let state = MockNotificationStateStore()
        return (NotificationService(center: center, stateStore: state), center, state)
    }

    private func weekly(pct: Int) -> RateWindowSnapshot {
        RateWindowSnapshot(
            kind: .weekly, pct: pct, utilization: Double(pct),
            resetDate: Date().addingTimeInterval(86_400), windowDuration: 604_800,
            isIdle: false, relativeReset: "1d", absoluteReset: "Mon 09:00", pacing: nil
        )
    }

    @Test("escalations post under Antigravity's own identifiers, subtitled Google")
    func escalation() {
        let (service, center, state) = makeSUT()
        state.levels["lastLevel_antigravityWeekly"] = UsageLevel.green.rawValue
        service.evaluateAntigravity(windows: [weekly(pct: 96)], toggles: AntigravityUsageStoreTests.toggles())
        #expect(center.addedIDs.contains("escalation_antigravityWeekly"))
        #expect(!center.addedIDs.contains { $0.contains("muse") || $0.contains("codex") })
        #expect(center.content(for: "escalation_antigravityWeekly")?.subtitle == "Google")
    }

    @Test("its sub-switch silences it and drops its reminders, not Muse's")
    func subSwitch() {
        let (service, center, _) = makeSUT()
        var antigravity = WindowProviderNotificationToggles.default
        antigravity.enabled = false
        service.evaluateAntigravity(windows: [weekly(pct: 96)], toggles: AntigravityUsageStoreTests.toggles(antigravity: antigravity))
        #expect(center.addedIDs.isEmpty)
        #expect(center.removedIDs.contains("reminder_antigravity_weekly"))
        #expect(!center.removedIDs.contains("reminder_muse_weekly"))
    }

    @Test("the sign-in alert follows its own switch")
    func loginNeeded() {
        let (service, center, _) = makeSUT()
        var antigravity = WindowProviderNotificationToggles.default
        antigravity.tokenExpired = true
        service.notifyAntigravityLoginNeeded(toggles: AntigravityUsageStoreTests.toggles(antigravity: antigravity))
        #expect(center.addedIDs == ["antigravity_login_needed"])
    }
}

// MARK: - Provider vocabulary

@Suite("Antigravity provider model")
struct AntigravityProviderModelTests {

    @Test("Antigravity is a window-based provider named Google, with its own mode and section")
    func names() {
        #expect(MetricProvider.antigravity.displayName == "Google")
        #expect(MetricProvider.antigravity.toolName == "Antigravity")
        #expect(MetricProvider.antigravity.isWindowBased)
        #expect(ProviderMode(provider: .antigravity) == .antigravity)
        #expect(HomeSection(provider: .antigravity) == .antigravity)
    }

    @Test("every Antigravity kind maps back to Antigravity and its window")
    func kinds() {
        let segments: [MenuBarSegmentKind] = [.antigravitySession, .antigravityWeekly, .antigravitySessionPacing, .antigravityWeeklyPacing]
        #expect(segments.allSatisfy { $0.provider == .antigravity })
        let elements: [PopoverElementKind] = [.antigravitySession, .antigravityWeekly, .antigravitySessionPacing, .antigravityWeeklyPacing]
        #expect(elements.allSatisfy { $0.provider == .antigravity })
    }

    @Test("a first enable puts its weekly window in the menu bar, Muse's its session")
    func seeding() {
        let empty = MenuBarComposition(segments: [])
        #expect(empty.addingProviderSegments(.antigravity).segments.map(\.kind) == [.antigravityWeekly])
        #expect(empty.addingProviderSegments(.muse).segments.map(\.kind) == [.museSession])
    }

    @Test("capabilities name Antigravity explicitly: no History, one widget")
    func capabilities() {
        #expect(ProviderCapability.history.support(for: .antigravity) == .none)
        #expect(ProviderCapability.widgets.isSupported(by: .antigravity))
        #expect(!ProviderCapability.perModel.isSupported(by: .antigravity))
    }
}

// MARK: - Codex credits display (found on the five-column dashboard)

@Suite("Codex credits balance display")
struct CodexCreditsDisplayTests {

    @Test("the API's ten-place decimal string shows with at most two places")
    func balance() {
        let locale = Locale.current
        let expected = 1729.45275.formatted(.number.precision(.fractionLength(0...2)).locale(locale))
        #expect(CodexCredits(hasCredits: true, balance: "1729.4527500000").displayBalance == expected)
        #expect(CodexCredits(hasCredits: true, balance: "12").displayBalance == 12.0.formatted(.number.precision(.fractionLength(0...2))))
        #expect(CodexCredits(hasCredits: true, balance: "n/a").displayBalance == "n/a")
        #expect(CodexCredits(hasCredits: true, balance: nil).displayBalance == nil)
    }
}

// MARK: - Tier

@Suite("Antigravity tier")
struct AntigravityTierTests {

    private static let sessionAnswer = """
    {"jsonrpc":"2.0","result":{"protocolVersion":1,"agentCapabilities":{"_meta":{"antigravity":{"tier":true}}}},"id":1}
    {"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"S1","update":{"sessionUpdate":"usage_update","used":0}}}
    {"jsonrpc":"2.0","result":{"sessionId":"S1","models":{"availableModels":[]},"_meta":{"antigravity":{"tier":{"name":"Google AI Ultra","id":"g1-ultra-lite-tier","upgradeUri":"https://antigravity.google/g1-upgrade"}}}},"id":2}
    """

    @Test("the session's answer carries the session id and the tier's name")
    func parse() {
        let probe = AntigravityTier.parse(Data(Self.sessionAnswer.utf8))
        #expect(probe == AntigravityTier.Probe(sessionId: "S1", tierName: "Google AI Ultra"))
    }

    @Test("a refused session means agy is signed out; no answer yet is nil")
    func parseOther() {
        let refused = #"{"jsonrpc":"2.0","error":{"code":-32000,"message":"Authentication required"},"id":2}"#
        #expect(AntigravityTier.parse(Data(refused.utf8))?.needsSignIn == true)
        let handshakeOnly = #"{"jsonrpc":"2.0","result":{"protocolVersion":1},"id":1}"#
        #expect(AntigravityTier.parse(Data(handshakeOnly.utf8)) == nil)
        #expect(AntigravityTier.parse(Data("not json\n".utf8)) == nil)
    }

    @Test("the badge drops the brand and a trailing Quota or Tier")
    func shortLabel() {
        #expect(AntigravityTier.shortLabel("Google AI Ultra") == "Ultra")
        #expect(AntigravityTier.shortLabel("Google AI Pro") == "Pro")
        #expect(AntigravityTier.shortLabel("Antigravity Starter Quota") == "Starter")
        #expect(AntigravityTier.shortLabel("Enterprise") == "Enterprise")
        #expect(AntigravityTier.shortLabel("Google") == "Google")
    }

    @Test("the requests open a session in TokenEater's folder and prompt nothing")
    func requests() throws {
        let lines = String(decoding: AntigravityCLIClient.tierRequests(directory: "/x/agy-tier-check"), as: UTF8.self)
            .split(separator: "\n")
        #expect(lines.count == 2)
        let session = try #require(try JSONSerialization.jsonObject(with: Data(lines[1].utf8)) as? [String: Any])
        #expect(session["method"] as? String == "session/new")
        #expect((session["params"] as? [String: Any])?["cwd"] as? String == "/x/agy-tier-check")
        #expect(!lines.contains { $0.contains("session/prompt") })
        #expect(AntigravityCLIClient.defaultTierDirectory(home: "/Users/x")
                == "/Users/x/Library/Caches/com.tokeneater.app/agy-tier-check")
    }

    @Test("the client returns the tier, then deletes exactly that session's conversation")
    func fetchTierCleansUp() async throws {
        let seen = LockedArgs()
        let client = AntigravityCLIClient(
            candidates: ["/a/agy"], isExecutable: { _ in true },
            runner: { executable, arguments, _ in
                seen.set(executable, arguments)
                return AntigravityCLIClient.RunOutput(exitCode: 0, stdout: Data(), stderr: Data())
            },
            tierProbe: { _, directory, _ in
                #expect(directory == "/tmp/te-agy-tier-test")
                return AntigravityTier.Probe(sessionId: "S1", tierName: "Google AI Ultra")
            },
            tierDirectory: "/tmp/te-agy-tier-test"
        )
        #expect(try await client.fetchTier() == "Google AI Ultra")
        #expect(seen.arguments == ["--log-file", "/dev/null", "conversations", "clean", "--yes", "S1"])
    }

    @Test("signed out, or no answer: it throws and deletes nothing")
    func fetchTierFailures() async {
        let cleaned = LockedCount()
        func client(_ probe: AntigravityTier.Probe?) -> AntigravityCLIClient {
            AntigravityCLIClient(
                candidates: ["/a/agy"], isExecutable: { _ in true },
                runner: { _, _, _ in
                    cleaned.bump()
                    return AntigravityCLIClient.RunOutput(exitCode: 0, stdout: Data(), stderr: Data())
                },
                tierProbe: { _, _, _ in probe },
                tierDirectory: "/tmp/te-agy-tier-test"
            )
        }
        await #expect(throws: AntigravityCLIError.notLoggedIn) {
            try await client(AntigravityTier.Probe(needsSignIn: true)).fetchTier()
        }
        await #expect(throws: AntigravityCLIError.unreadableOutput) { try await client(nil).fetchTier() }
        #expect(cleaned.value == 0)
    }
}

@Suite("Antigravity tier in the store")
@MainActor
struct AntigravityStoreTierTests {

    private func makeStore(_ repo: MockAntigravityUsageRepository, defaults: UserDefaults) -> AntigravityUsageStore {
        let store = AntigravityUsageStore(repository: repo, sharedFileService: MockAntigravitySharedFileService(),
                                          notificationService: MockNotificationService(), defaults: defaults)
        store.notifTogglesProvider = { AntigravityUsageStoreTests.toggles() }
        store.setEnabled(true)
        return store
    }

    private func settle(until done: () -> Bool) async {
        for _ in 0..<200 where !done() {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    @Test("an answer brings the tier once a day, shown short on the badge and the Settings card")
    func checkedOnce() async {
        let repo = MockAntigravityUsageRepository()
        let defaults = AntigravityUsageStoreTests.freshDefaults()
        let store = makeStore(repo, defaults: defaults)
        await store.refresh(force: true)
        await settle { store.tierName != nil }
        #expect(store.tierName == "Google AI Ultra")
        #expect(store.planLabel == "Ultra")
        #expect(store.connectionStatus.contains("Ultra"))

        await store.refresh(force: true)
        await settle { false }
        #expect(repo.tierCallCount == 1)

        let relaunched = makeStore(MockAntigravityUsageRepository(), defaults: defaults)
        #expect(relaunched.planLabel == "Ultra")
        store.setEnabled(false)
        relaunched.setEnabled(false)
    }

    @Test("a sign-in change asks again at the next answer")
    func authChange() async {
        let repo = MockAntigravityUsageRepository()
        let store = makeStore(repo, defaults: AntigravityUsageStoreTests.freshDefaults())
        await store.refresh(force: true)
        await settle { repo.tierCallCount == 1 && store.tierName != nil }
        repo.stubbedTier = "Google AI Pro"
        store.handleAuthChange()
        await store.refresh(force: true)
        await settle { store.tierName == "Google AI Pro" }
        #expect(repo.tierCallCount == 2)
        #expect(store.planLabel == "Pro")
        store.setEnabled(false)
    }

    @Test("a failed check keeps the last tier and waits an hour, not a day")
    func failure() async throws {
        let repo = MockAntigravityUsageRepository()
        repo.stubbedTierError = AntigravityCLIError.timedOut
        let defaults = AntigravityUsageStoreTests.freshDefaults()
        defaults.set("Google AI Ultra", forKey: AntigravityUsageStore.tierKey)
        let store = makeStore(repo, defaults: defaults)
        await store.refresh(force: true)
        await settle { repo.tierCallCount == 1 }
        await settle { false }
        #expect(store.planLabel == "Ultra")
        let next = try #require(defaults.object(forKey: AntigravityUsageStore.tierNextCheckKey) as? Date)
        #expect(next.timeIntervalSinceNow < AntigravityUsageStore.tierRetryInterval + 5)
        #expect(next.timeIntervalSinceNow > AntigravityUsageStore.tierRetryInterval - 60)
        store.setEnabled(false)
    }

    @Test("signed out, the tier goes")
    func signedOut() async {
        let repo = MockAntigravityUsageRepository()
        let defaults = AntigravityUsageStoreTests.freshDefaults()
        defaults.set("Google AI Ultra", forKey: AntigravityUsageStore.tierKey)
        repo.stubbedError = AntigravityCLIError.notLoggedIn
        let store = makeStore(repo, defaults: defaults)
        await store.refresh(force: true)
        #expect(store.tierName == nil)
        #expect(defaults.string(forKey: AntigravityUsageStore.tierKey) == nil)
        store.setEnabled(false)
    }
}
