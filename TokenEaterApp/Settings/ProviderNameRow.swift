import SwiftUI

/// The name a window provider (Codex, Muse, Antigravity) goes by on the
/// dashboard, the mode pills, the popover, its notifications and its widget,
/// inside that provider's card in Settings > Providers. Claude's accounts
/// carry their own names, set from their rows.
///
/// Edits a local draft and saves it on Return, on losing focus and when the
/// card goes away. An empty field, or the tool's own name, gives the provider
/// back its own name, which the placeholder shows.
struct ProviderNameRow: View {
    let provider: MetricProvider

    @EnvironmentObject private var settingsStore: SettingsStore
    @State private var draft = ""

    var body: some View {
        HStack(spacing: DS.Spacing.xs) {
            Text("settings.providers.name")
                .font(.system(size: 11))
                .foregroundStyle(DS.Palette.textSecondary)
                .fixedSize()
            AccountNameField(name: $draft, placeholder: provider.toolName, onCommit: commit)
                .frame(maxWidth: 220)
            Spacer(minLength: 0)
        }
        .help(String(localized: "settings.providers.name.help"))
        .onAppear { draft = settingsStore.providerNames.custom(provider) ?? "" }
        .onDisappear(perform: commit)
    }

    private func commit() {
        settingsStore.setProviderName(draft, for: provider)
        let saved = settingsStore.providerNames.custom(provider) ?? ""
        if draft != saved { draft = saved }
    }
}
