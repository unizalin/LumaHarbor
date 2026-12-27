import AdjustmentUI
import SwiftUI
import Localization

/// Roadmap Phase 5 Task 5.3: reachable through the standard macOS
/// Preferences/Settings menu item (⌘,) via the `Settings` scene declared in
/// `LumaHarborMainApp`. Binds the same `@AppStorage("appTheme")` key
/// `RootView` reads for `.preferredColorScheme(_:)`, so a change here is
/// visible in the main window (and every sheet) immediately -- and applies
/// it to its own window too, so this window never disagrees with the
/// choice it just collected.
struct SettingsView: View {
    @AppStorage("appTheme") private var theme: AppTheme = .default
    @AppStorage(FirstEditPreference.storageKey) private var isFirstEditOn = FirstEditPreference.defaultValue

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SheetRow(L10n.t("Appearance")) {
                Picker(L10n.t("Appearance"), selection: $theme) {
                    ForEach(AppTheme.allCases, id: \.self) { candidate in
                        Text(candidate.displayName).tag(candidate)
                    }
                }
                .sheetChoices()
            }

            SheetRow(L10n.t("One-Tap Edit"), showsControlLabel: true) {
                FirstEditPreferenceToggle(isOn: $isFirstEditOn)
            }
        }
        .padding(20)
        .frame(width: 440)
        // Integration hardening review finding: this window let the user
        // pick a theme but never applied it to itself, so it stayed on the
        // system appearance regardless of the choice -- the one window
        // that could visibly disagree with its own setting.
        .preferredColorScheme(theme.colorScheme)
    }
}
