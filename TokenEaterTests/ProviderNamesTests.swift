import Testing
import Foundation

@Suite("Provider names")
struct ProviderNamesTests {

    @Test("with no name given, each provider keeps its tool name and its company's")
    func defaults() {
        let names = ProviderNames()
        #expect(names.name(for: .codex) == "Codex")
        #expect(names.label(for: .codex) == "OpenAI")
        #expect(names.name(for: .antigravity) == "Antigravity")
        #expect(names.label(for: .muse) == "Meta")
        #expect(names.custom(.codex) == nil)
    }

    @Test("a name replaces both, trimmed to one line of at most 12 characters")
    func custom() {
        var names = ProviderNames()
        names.set("  Gemini\nwork account ", for: .antigravity)
        #expect(names.name(for: .antigravity) == "Gemini work")
        #expect(names.label(for: .antigravity) == "Gemini work")
        #expect(names.name(for: .codex) == "Codex")
    }

    @Test("an empty name, or the tool's own, clears the entry")
    func clearing() {
        var names = ProviderNames()
        names.set("Work", for: .codex)
        names.set("   ", for: .codex)
        #expect(names.custom(.codex) == nil)
        names.set("Work", for: .muse)
        names.set("Muse", for: .muse)
        #expect(names.custom(.muse) == nil)
        #expect(names.stored.isEmpty)
    }

    @Test("Claude cannot be renamed here: its accounts carry their names")
    func claudeIgnored() {
        var names = ProviderNames()
        names.set("Mine", for: .claude)
        #expect(names.name(for: .claude) == "Claude")
        #expect(ProviderNames(stored: ["claude": "Mine", "nope": "X", "codex": "Work"]).stored == ["codex": "Work"])
    }

    @Test("it reads back what was stored")
    func load() throws {
        let defaults = try #require(UserDefaults(suiteName: "ProviderNamesTests.load"))
        defaults.removePersistentDomain(forName: "ProviderNamesTests.load")
        defaults.set(["muse": "Meta AI"], forKey: ProviderNames.storageKey)
        #expect(ProviderNames.load(from: defaults).name(for: .muse) == "Meta AI")
        defaults.removePersistentDomain(forName: "ProviderNamesTests.load")
    }
}

@Suite("Provider names reach the widget and the notifications")
@MainActor
struct ProviderNamesSurfaceTests {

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
                                          providerNames: { ProviderNames(stored: ["antigravity": "Gemini"]) })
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
