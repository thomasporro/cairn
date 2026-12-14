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
            case .tools:
                ToolsSettings()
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
    case tools

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appearance: "Appearance"
        case .tools: "Tools"
        }
    }

    var symbol: String {
        switch self {
        case .appearance: "paintpalette"
        case .tools: "wrench.and.screwdriver"
        }
    }
}

struct ToolsSettings: View {
    @AppStorage("externalMergeToolCommand") private var mergeToolCommand = ""

    private enum Preset: String, CaseIterable, Identifiable {
        case gitDefault = ""
        case fileMerge = "opendiff \"$LOCAL\" \"$REMOTE\" -ancestor \"$BASE\" -merge \"$MERGED\""
        case vsCode = "code --wait --merge \"$REMOTE\" \"$LOCAL\" \"$BASE\" \"$MERGED\""
        case kaleidoscope = "ksdiff --merge --output \"$MERGED\" --base \"$BASE\" -- \"$LOCAL\" --snapshot \"$REMOTE\" --snapshot"

        var id: String { rawValue }

        var title: String {
            switch self {
            case .gitDefault: "Git default (merge.guitool)"
            case .fileMerge: "FileMerge (opendiff)"
            case .vsCode: "Visual Studio Code"
            case .kaleidoscope: "Kaleidoscope"
            }
        }
    }

    var body: some View {
        Section {
            Picker("Preset", selection: $mergeToolCommand) {
                ForEach(Preset.allCases) { preset in
                    Text(preset.title).tag(preset.rawValue)
                }
                if !Preset.allCases.contains(where: { $0.rawValue == mergeToolCommand }) {
                    Text("Custom").tag(mergeToolCommand)
                }
            }

            TextField("Command", text: $mergeToolCommand, prompt: Text("Leave empty to use git merge.guitool"))
        } header: {
            Text("External Merge Tool")
        } footer: {
            Text("Supports $BASE, $LOCAL, $REMOTE, and $MERGED placeholders.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
