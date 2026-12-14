import SwiftUI

/// The Settings window (Command-Comma). One tab per topic; each tab is a grouped
/// Form sized to its content so the window fits without unnecessary scroll bars.
struct SettingsView: View {
    @Bindable var model: RepoModel

    var body: some View {
        TabView(selection: $model.settingsTab) {
            ForEach(SettingsTab.allCases) { tab in
                page(tab)
                    .tabItem { Label(tab.title, systemImage: tab.symbol) }
                    .tag(tab)
            }
        }
        .noInitialFocus()
    }

    @ViewBuilder
    private func page(_ tab: SettingsTab) -> some View {
        Form {
            switch tab {
            case .appearance:
                AppearanceSettings()
            }
        }
        .formStyle(.grouped)
        .fitsContent()
        .frame(width: Layout.settingsWidth)
    }
}

/// The Settings tabs. Snapshot mode walks through every case.
enum SettingsTab: String, CaseIterable, Identifiable {
    case appearance

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appearance: "Appearance"
        }
    }

    var symbol: String {
        switch self {
        case .appearance: "paintpalette"
        }
    }
}
