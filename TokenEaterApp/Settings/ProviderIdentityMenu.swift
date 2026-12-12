import SwiftUI

/// The "…" menu of a window provider's card (Codex, Muse, Antigravity) in
/// Settings > Providers, with the same "Name and colour…" item and the same
/// editor as a Claude account's row (`ClaudeAccountRow`): the name field, then
/// the colour swatches, saved as they change and when the editor closes.
///
/// An empty name gives the provider back its own, which the field's
/// placeholder shows; "no colour", the first swatch, takes its colour off.
/// See `ProviderIdentities` for where each one shows.
struct ProviderIdentityMenu: View {
    let provider: MetricProvider

    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var themeStore: ThemeStore

    @State private var isEditing = false
    @State private var draftName = ""
    @State private var draftColor = ""

    var body: some View {
        Menu {
            Button(String(localized: "accounts.row.edit")) { beginEditing() }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(DS.Palette.textSecondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        // Padding and hit area on the Menu itself: under the borderless style
        // AppKit redraws the label and drops anything applied inside it.
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .help(String(localized: "accounts.row.more"))
        .popover(isPresented: $isEditing, arrowEdge: .bottom) {
            editor
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            caption("accounts.details.name")
            AccountNameField(name: $draftName, placeholder: provider.toolName, onCommit: saveEdits)
                .help(String(localized: "tooltip.settings.provider.nameField"))
            caption("accounts.details.color")
            AccountColorPicker(
                colorHex: $draftColor,
                taken: takenColors,
                riskColors: themeStore.current.gaugeRiskColors,
                allowsNone: true,
                alikeWarning: "providers.color.alike"
            )
        }
        .padding(DS.Spacing.md)
        .frame(width: 360)
        .onChange(of: draftColor) { _, _ in saveEdits() }
        .onDisappear(perform: saveEdits)
    }

    private func caption(_ key: LocalizedStringKey) -> some View {
        Text(key)
            .font(DS.Typography.micro)
            .tracking(1.2)
            .textCase(.uppercase)
            .foregroundStyle(DS.Palette.textTertiary)
    }

    /// The colours the Claude accounts and the other providers wear, marked
    /// in the swatches so two marks are not picked alike by accident.
    private var takenColors: [String] {
        settingsStore.claudeAccounts.map(\.colorHex)
            + MetricProvider.allCases
                .filter { $0 != provider }
                .compactMap { settingsStore.providerIdentities.colorHex(for: $0) }
    }

    private func beginEditing() {
        draftName = settingsStore.providerIdentities.customName(provider) ?? ""
        draftColor = settingsStore.providerIdentities.colorHex(for: provider) ?? ""
        isEditing = true
    }

    private func saveEdits() {
        settingsStore.setProviderName(draftName, for: provider)
        settingsStore.setProviderColor(draftColor.isEmpty ? nil : draftColor, for: provider)
    }
}
