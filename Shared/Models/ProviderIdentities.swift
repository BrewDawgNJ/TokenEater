import Foundation

/// The name and colour a user gives each window-based provider (Codex, Muse,
/// Antigravity) from the "Name and colour…" item of its card's menu in
/// Settings > Providers, the way a Claude account gets its own. Claude has no
/// entry: each Claude account already carries a name and a colour.
///
/// The name shows wherever the app would otherwise name the tool: the
/// dashboard's column headers and card labels, the mode pills, Studio's scope
/// picker, the popover's section headers, notification subtitles and the
/// provider's own widget. The colour marks the provider the way an account's
/// colour marks the account, as a dot beside its name on the column header,
/// the mode pill, the scope picker and the popover header; values keep their
/// risk colours.
///
/// Names live under `namesKey`, colours under `colorsKey`, both as
/// `[provider rawValue: value]`. A provider with no entry keeps its default
/// name and wears no colour. A name follows the account rules (one line, at
/// most `AccountNameRules.maxLength` characters), since it lands on the same
/// narrow surfaces as an account's.
struct ProviderIdentities: Equatable, Sendable {
    static let namesKey = "providerNames"
    static let colorsKey = "providerColors"

    private(set) var names: [String: String]
    private(set) var colors: [String: String]

    init(names: [String: String] = [:], colors: [String: String] = [:]) {
        var keptNames: [String: String] = [:]
        var keptColors: [String: String] = [:]
        for (key, raw) in names {
            guard let provider = Self.renamable(key) else { continue }
            let name = Self.clean(raw)
            if !name.isEmpty, name != provider.toolName { keptNames[key] = name }
        }
        for (key, raw) in colors {
            guard Self.renamable(key) != nil, let hex = AccountPalette.normalizedHex(raw) else { continue }
            keptColors[key] = hex
        }
        self.names = keptNames
        self.colors = keptColors
    }

    /// What the app reads at launch and what the notification service reads
    /// when it posts.
    static func load(from defaults: UserDefaults = .standard) -> ProviderIdentities {
        ProviderIdentities(
            names: defaults.dictionary(forKey: namesKey) as? [String: String] ?? [:],
            colors: defaults.dictionary(forKey: colorsKey) as? [String: String] ?? [:]
        )
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(names, forKey: Self.namesKey)
        defaults.set(colors, forKey: Self.colorsKey)
    }

    /// Only window providers: Claude's identities belong to its accounts.
    static func isRenamable(_ provider: MetricProvider) -> Bool { provider.isWindowBased }

    private static func renamable(_ key: String) -> MetricProvider? {
        MetricProvider(rawValue: key).flatMap { isRenamable($0) ? $0 : nil }
    }

    /// The user's name for the provider, nil when they gave none.
    func customName(_ provider: MetricProvider) -> String? { names[provider.rawValue] }

    /// Where the tool's name would show (column headers, pills, section
    /// headers, widgets): the user's name, else "Codex", "Muse", "Antigravity".
    func name(for provider: MetricProvider) -> String { customName(provider) ?? provider.toolName }

    /// Where the company's name would show (glance-card labels, notification
    /// subtitles): the user's name, else "OpenAI", "Meta", "Google".
    func label(for provider: MetricProvider) -> String { customName(provider) ?? provider.displayName }

    /// The provider's colour as `#RRGGBB`, nil while it wears none.
    func colorHex(for provider: MetricProvider) -> String? { colors[provider.rawValue] }

    /// Sets or, for an empty name or the tool's own, clears the provider's
    /// name. Claude is ignored.
    mutating func setName(_ raw: String, for provider: MetricProvider) {
        guard Self.isRenamable(provider) else { return }
        let name = Self.clean(raw)
        names[provider.rawValue] = name.isEmpty || name == provider.toolName ? nil : name
    }

    /// Sets the provider's colour, or takes it off for nil or anything that
    /// is not a colour. Claude is ignored.
    mutating func setColor(_ hex: String?, for provider: MetricProvider) {
        guard Self.isRenamable(provider) else { return }
        colors[provider.rawValue] = hex.flatMap(AccountPalette.normalizedHex)
    }

    static func clean(_ raw: String) -> String {
        AccountNameRules.sanitize(raw, fallback: "")
    }
}
