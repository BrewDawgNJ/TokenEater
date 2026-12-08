import Foundation

/// The names a user gives the window-based providers (Codex, Muse,
/// Antigravity), shown wherever the app would otherwise name the tool: the
/// dashboard's column headers and glance-card labels, the mode pills, the
/// popover's section headers, notification subtitles and the provider's own
/// widget. Claude has no entry: each Claude account already carries a name.
///
/// Stored as `[provider rawValue: name]` under `storageKey`. A provider with
/// no entry keeps its default names. A name follows the account rules (one
/// line, at most `AccountNameRules.maxLength` characters), since it lands on
/// the same narrow surfaces as an account's.
struct ProviderNames: Equatable, Sendable {
    static let storageKey = "providerNames"

    private(set) var stored: [String: String]

    init(stored: [String: String] = [:]) {
        var kept: [String: String] = [:]
        for (key, raw) in stored {
            guard let provider = MetricProvider(rawValue: key), Self.isRenamable(provider) else { continue }
            let name = Self.clean(raw)
            if !name.isEmpty, name != provider.toolName { kept[key] = name }
        }
        self.stored = kept
    }

    /// What the app reads at launch and what the notification service reads
    /// when it posts.
    static func load(from defaults: UserDefaults = .standard) -> ProviderNames {
        ProviderNames(stored: defaults.dictionary(forKey: storageKey) as? [String: String] ?? [:])
    }

    /// Only window providers: Claude's names belong to its accounts.
    static func isRenamable(_ provider: MetricProvider) -> Bool { provider.isWindowBased }

    /// The user's name for the provider, nil when they gave none.
    func custom(_ provider: MetricProvider) -> String? { stored[provider.rawValue] }

    /// Where the tool's name would show (column headers, pills, section
    /// headers, widgets): the user's name, else "Codex", "Muse", "Antigravity".
    func name(for provider: MetricProvider) -> String { custom(provider) ?? provider.toolName }

    /// Where the company's name would show (glance-card labels, notification
    /// subtitles): the user's name, else "OpenAI", "Meta", "Google".
    func label(for provider: MetricProvider) -> String { custom(provider) ?? provider.displayName }

    /// Sets or, for an empty name or the tool's own, clears the provider's
    /// name. Claude is ignored.
    mutating func set(_ raw: String, for provider: MetricProvider) {
        guard Self.isRenamable(provider) else { return }
        let name = Self.clean(raw)
        stored[provider.rawValue] = name.isEmpty || name == provider.toolName ? nil : name
    }

    static func clean(_ raw: String) -> String {
        AccountNameRules.sanitize(raw, fallback: "")
    }
}
