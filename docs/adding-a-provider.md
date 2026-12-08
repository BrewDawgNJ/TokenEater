# Adding a provider

How a new usage provider joins TokenEater as a peer of Claude, Codex, Muse and Antigravity. Written from adding Muse (Meta), the third provider, and checked by adding Antigravity (Google), the fourth; follow the same steps for the next one. Read [`AGENTS.md`](../AGENTS.md) first: its SwiftUI rules and shared-file rules apply to every step here.

## Is it a window-based provider?

Claude reports named buckets (5-hour, 7-day, per-model weeks, Extra Credits) and has accounts. Codex and Muse report a list of rolling windows (a short one, a week), each a percentage with a reset time. A provider that reports windows is **window-based** (`MetricProvider.isWindowBased`), and almost every surface already handles it generically:

- `RateWindowSnapshot` / `RateWindowKind` (`Shared/Models/RateWindowKind.swift`) are the shared window shape; `RateWindowSnapshot.make` derives the countdown strings and pacing, so every provider paces and colours alike.
- `WindowedUsageStore` and `WindowProviderStores` (`TokenEaterApp/Components/WindowProviderStores.swift`) are how views read a provider's store without naming its type.
- `NotificationService.evaluateWindows` fires threshold, pacing, rollover and reminder alerts for any window-based provider, gated by its `WindowProviderNotificationToggles`.
- `MenuBarRenderer.RenderData.windowSegment(for:)`, `PopoverMetricResolver.providerWindow`, `WindowHeroCard` and `MonitoringView.gridWindows(of:)` draw any provider's windows.

A provider whose quota is not windows (requests per day, a credit balance only) needs its own vocabulary and is out of scope for this guide.

## Checklist

The compiler finds most of it: add the enum cases first and every exhaustive `switch` that needs a decision stops the build. What the compiler cannot find is listed under "Not compiler-checked".

### 1. Data layer (`Shared/`)

| File | What |
|------|------|
| `Models/<P>UsageModels.swift` | `Codable` payload, tolerant decoding (`try?` per field), a `Cached<P>Usage { usage, fetchDate }`, and an auth/connection state enum that never carries a token or an email. |
| `Helpers/<P>WindowResolver.swift` | Payload to `[RateWindowSnapshot]` through `RateWindowSnapshot.make`. Classify windows by declared duration (`RateWindowKind.classify(seconds:)`), never by position. Mark idle windows. |
| `Services/<P>...` + `Services/Protocols/<P>...Protocol.swift` + `TokenEaterTests/Mocks/Mock<P>...swift` | One protocol and one mock per service; `scripts/check-docs.py` enforces it. Muse has `MuseCLIClient` (runs `muse usage --json`, so the app never reads the login) and `MuseSharedFileService`; Antigravity the same pair over `agy`. A CLI provider runs its command through `CLIProcess` (minimal environment, watchdog, exit through `terminationHandler`) and passes the switch that stops the CLI updating itself. |
| `Services/<P>SharedFileService.swift` | Copy `MuseSharedFileService`: its own `<p>.json` next to `shared.json`, read-modify-write through `loadFresh()`. Never put a token, email or account id in it: the sandboxed widget can read the whole directory. |
| `Repositories/<P>UsageRepository.swift` | Fetch, then write the shared file. Only write a payload that has numbers. |
| `Stores/<P>UsageStore.swift` | Copy `MuseUsageStore` (or `CodexUsageStore` for an HTTP API with a token): `setEnabled`, refresh with a generation counter, backoff, fast mode, `refreshIfStale`, `resetConnection`, `testConnection`, notifications through `notifTogglesProvider`. `@MainActor final class ...: ObservableObject`, no `@Observable`. |

### 2. Provider vocabulary

- `MetricProvider` (`Shared/Models/MenuBarCompositionModels.swift`): the case, `displayName` (the company: "OpenAI", "Meta"), `toolName` (the tool: "Codex", "Muse"), `isWindowBased`.
- `ProviderMode`: the case, `init(provider:)`, `provider`.
- `HomeSection` (`DashboardCompositionModels.swift`): the case, its storage id, `init(provider:)`, and its place in `HomeSectionOrder.defaultOrder`.
- `MenuBarSegmentKind` and `PopoverElementKind`: `<p>Session`, `<p>Weekly`, `<p>SessionPacing`, `<p>WeeklyPacing`, added to `family`, `provider`, `isPacing`, `isPresenceGated`, `symbolName`, and the `windowKind` / `windowUsage` / `windowPacing` helpers at the bottom of each file. Raw values are additive: an older build drops what it does not know.
- `ProviderCapability`: an explicit `switch` row for every capability. Never `provider == .claude ? a : b`, which silently gives the new provider Codex's answer.
- `ProviderGlyph`: a new shape on the same 24-unit grid, a different order of symmetry (Claude 8, OpenAI 6, Meta 2). No company logos.
- `ModelKind` / `ModelFamily` (`UsageHistoryModels.swift`): a `<p>:` model prefix and a `static func <p>(model:)`; `provider` derives from the prefix.

### 3. Notifications

- `NotificationService.Surface`: `<p>Session`, `<p>Weekly`, their `provider`, `bodyFamily`, `usesCountdownBody`, `init(provider:kind:)`.
- `NotificationToggles.<p>: WindowProviderNotificationToggles` and `windowToggles(for:)`.
- `NotificationServiceProtocol`: `evaluate<P>`, `cancel<P>Reminders`, a login alert; implement them as one-liners over `evaluateWindows` / `cancelReminders`, and add them to `MockNotificationService`.
- `NotificationSettingsStore`: the seven switches under `notif<P>...` keys and `<p>Toggles`.

### 4. Settings and wiring

- `SettingsStore`: `<p>Enabled` with the once-per-install auto-enable (`resolve<P>Enabled`, a probe that reads nothing sensitive), `activeProviders`, `runningSections`, `modeChoices`, and `seedProviderOnce(.<p>)` in its `didSet` and at the end of `init`, so the first enable adds the provider to the All popover and menu bar once.
- `TokenEaterApp.swift`: construct the store, hand it to `AppDelegate` and `StatusBarController`.
- `StatusBarController`: inject it into both `.environmentObject` chains, add its `objectWillChange` to `observeStoreChanges()`, and forward margin, schedule, interval, notification settings, the enable switch, wake and Refresh to it.
- `WindowProviderStores`: a field, a case in `store(for:)`, and the `WindowedUsageStore` conformance.
- `TokenFileMonitor`: watch the provider's login file if it has one (fingerprint only, never content).

### 5. Surfaces (`TokenEaterApp/`)

Most follow from step 2 through `WindowProviderStores`; these name providers and need a line each:

- `MonitoringView.blockContent` (hero, windows, pacing, extraCredits, footer), `columnHeader`, the plan badges and the refresh button; a `<P>FooterPills` view.
- `ComposablePopoverView.PopoverSectionHeader`, `PopoverCells.PlanBadgeCell` (both badge rows).
- `ProviderStatusNotice` (error copy, no-window copy).
- `ProvidersSectionView` (a `ProviderCard` with Check and Reset), `NotificationsSectionView` (a column in every row that applies), onboarding (`OnboardingViewModel.setupState`, `ProviderSetupCard`, shown only when the tool is installed).
- `DiagnosticReporter`: a section, with nothing that identifies the user.

### 6. History and widget

- `SessionHistoryService.Source.<p>` with its root and its own cache file, a `<P>HistoryParser` producing `HistoryFileCacheEntry` buckets of uncached input + cache writes + output, and a leg in `CombinedSessionHistoryService` gated by `<p>Enabled`.
- A new widget kind (`<P>UsageWidget`, `<P>Provider`, `<P>Entry`, `<P>UsageWidgetView`) registered in `TokenEaterWidgetBundle`. Never rename an existing kind.

### 7. Strings, docs, tests

- EN and FR strings: `<p>.status.*`, `<p>.error.*`, `notif.*.<p>.*`, `onboarding.provider.<p>.*`, `capability.widgets.<p>`, `menuBarSegment.<p>*`, `popoverElement.<p>*`, `widget.*.<p>`.
- `AGENTS.md` inventories (stores, helpers), the feature index, the widget list; `README.md`'s provider list and its privacy section (what is read, what is sent where).
- Tests: decoding, resolver, store, notifications (identifiers under the provider's name, sub-switch isolation), layout seeding, history parser. Test suites that build a real `SettingsStore` must pin `<p>Enabled` in `UserDefaults`, or the first-launch probe reads the machine running the tests.

## Lessons from adding Antigravity

- Ask the CLI for JSON with a minimal environment first, and look for what each run leaves behind: agy spawned an updater and wrote a log file on every call until told not to.
- Capture the real answer verbatim as a fixture before writing the decoder. Muse's live answer left out a field its schema promised.
- A statement copied next to Muse's can compile and still be wrong: a Combine chain whose first line alone was copied left Muse's chain with no subscriber. Build warnings ("expression is unused", "never used") are where those show.
- Test suites that build a real `SettingsStore` or `OnboardingViewModel` must pin the new provider off, or they read the machine running the tests.

## Not compiler-checked

- Two-way checks: `grep -rnE '== \.(claude|codex)\b|!= \.(claude|codex)\b'`. Each one either asks "is this Claude?" (accounts, fine) or assumes the only other provider is Codex (wrong now).
- Lists of providers written out: `grep -rn '\.claude, \.codex'`.
- Copy that says "Codex" where it means "the other provider".
- Template seeding: the built-in popover templates name Claude and Codex only; `SettingsStore.seededPopover` maps Codex's cells onto a later provider with `mappingWindowCells(from:to:)`.
- `HomeSectionOrder`, `MonitoringColumns`, `PopoverSectionGrouping` tests that compare exact section lists.
