import Testing
import Foundation

@Suite("Provider names and colours")
struct ProviderIdentitiesTests {

    @Test("with nothing given, each provider keeps its tool name and its company's, and wears no colour")
    func defaults() {
        let identities = ProviderIdentities()
        #expect(identities.name(for: .codex) == "Codex")
        #expect(identities.label(for: .codex) == "OpenAI")
        #expect(identities.name(for: .antigravity) == "Antigravity")
        #expect(identities.label(for: .muse) == "Meta")
        #expect(identities.customName(.codex) == nil)
        #expect(identities.colorHex(for: .codex) == nil)
    }

    @Test("a name replaces both, trimmed to one line of at most 12 characters")
    func custom() {
        var identities = ProviderIdentities()
        identities.setName("  Gemini\nwork account ", for: .antigravity)
        #expect(identities.name(for: .antigravity) == "Gemini work")
        #expect(identities.label(for: .antigravity) == "Gemini work")
        #expect(identities.name(for: .codex) == "Codex")
    }

    @Test("an empty name, or the tool's own, clears the entry")
    func clearingName() {
        var identities = ProviderIdentities()
        identities.setName("Work", for: .codex)
        identities.setName("   ", for: .codex)
        #expect(identities.customName(.codex) == nil)
        identities.setName("Work", for: .muse)
        identities.setName("Muse", for: .muse)
        #expect(identities.customName(.muse) == nil)
        #expect(identities.names.isEmpty)
    }

    @Test("a colour is normalized, and nil or a non-colour takes it off")
    func colours() {
        var identities = ProviderIdentities()
        identities.setColor("#34a853", for: .antigravity)
        #expect(identities.colorHex(for: .antigravity) == "#34A853")
        identities.setColor("not a colour", for: .antigravity)
        #expect(identities.colorHex(for: .antigravity) == nil)
        identities.setColor("#34A853", for: .antigravity)
        identities.setColor(nil, for: .antigravity)
        #expect(identities.colors.isEmpty)
    }

    @Test("Claude takes neither here: its accounts carry their own")
    func claudeIgnored() {
        var identities = ProviderIdentities()
        identities.setName("Mine", for: .claude)
        identities.setColor("#34A853", for: .claude)
        #expect(identities.name(for: .claude) == "Claude")
        #expect(identities.colorHex(for: .claude) == nil)
        let loaded = ProviderIdentities(names: ["claude": "Mine", "nope": "X", "codex": "Work"],
                                        colors: ["claude": "#34A853", "muse": "#34a853", "codex": "red"])
        #expect(loaded.names == ["codex": "Work"])
        #expect(loaded.colors == ["muse": "#34A853"])
    }

    @Test("it reads back what it saved")
    func roundTrip() throws {
        let suite = "ProviderIdentitiesTests.roundTrip"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        var identities = ProviderIdentities()
        identities.setName("Meta AI", for: .muse)
        identities.setColor("#34A853", for: .muse)
        identities.save(to: defaults)
        let loaded = ProviderIdentities.load(from: defaults)
        #expect(loaded == identities)
        #expect(loaded.name(for: .muse) == "Meta AI")
        defaults.removePersistentDomain(forName: suite)
    }
}

@Suite("Provider names reach the widget and the notifications")
@MainActor
struct ProviderIdentitiesSurfaceTests {

    @Test("a running store writes its name into the widget's file; a stopped one waits until it starts")
    func widgetFile() async {
        let sharedFile = MockAntigravitySharedFileService()
        let store = AntigravityUsageStore(repository: MockAntigravityUsageRepository(), sharedFileService: sharedFile,
                                          notificationService: MockNotificationService())
        store.displayName = "Gemini"
        #expect(sharedFile.displayName == nil)

        store.notifTogglesProvider = { AntigravityUsageStoreTests.toggles() }
        store.setEnabled(true)
        #expect(sharedFile.displayName == "Gemini")

        store.displayName = nil
        #expect(sharedFile.displayName == nil)
        store.setEnabled(false)
    }

    @Test("a window provider's alert is subtitled with its name, Claude's is not")
    func subtitle() {
        let center = MockNotificationCenter()
        let state = MockNotificationStateStore()
        let service = NotificationService(center: center, stateStore: state,
                                          providerIdentities: { ProviderIdentities(names: ["antigravity": "Gemini"]) })
        state.levels["lastLevel_antigravityWeekly"] = UsageLevel.green.rawValue
        let window = RateWindowSnapshot(
            kind: .weekly, pct: 96, utilization: 96,
            resetDate: Date().addingTimeInterval(86_400), windowDuration: 604_800,
            isIdle: false, relativeReset: "1d", absoluteReset: "Mon 09:00", pacing: nil
        )
        service.evaluateAntigravity(windows: [window], toggles: AntigravityUsageStoreTests.toggles())
        #expect(center.content(for: "escalation_antigravityWeekly")?.subtitle == "Gemini")
    }
}
