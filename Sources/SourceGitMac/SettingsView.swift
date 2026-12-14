import AppKit
import GitCore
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
            case .git:
                GitSettings()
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
    case git
    case tools

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appearance: "Appearance"
        case .git: "Git"
        case .tools: "Tools"
        }
    }

    var symbol: String {
        switch self {
        case .appearance: "paintpalette"
        case .git: "point.3.connected.trianglepath.dotted"
        case .tools: "wrench.and.screwdriver"
        }
    }
}

/// Settings > Git: global identity (`git config --global`) and the default clone folder.
struct GitSettings: View {
    @Bindable private var settings = AppSettings.shared
    @State private var userName = ""
    @State private var userEmail = ""
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        Section {
            TextField("User Name", text: $userName, prompt: Text("Your Name"))
                .onSubmit(save)
            TextField("Email", text: $userEmail, prompt: Text("you@example.com"))
                .onSubmit(save)
            if let error {
                Text(error).font(.caption).foregroundStyle(SemanticColor.error)
            }
        } header: {
            Text("Identity")
        } footer: {
            Text("Saved to your global git config. Repositories can override it.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        Section("Clone") {
            LabeledContent("Default Folder") {
                HStack(spacing: Space.sm) {
                    Text(settings.value.defaultCloneDir)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(settings.value.defaultCloneDir)
                    Button("Choose…", action: chooseCloneDir)
                }
            }
        }
        .task {
            userName = await GitConfig.get("user.name", globalFile: settings.globalGitConfig)
            userEmail = await GitConfig.get("user.email", globalFile: settings.globalGitConfig)
            loaded = true
        }
        .onDisappear(perform: save)
    }

    private func save() {
        guard loaded else { return }
        let (name, email, file) = (userName, userEmail, settings.globalGitConfig)
        Task {
            do {
                try await GitConfig.set("user.name", name, globalFile: file)
                try await GitConfig.set("user.email", email, globalFile: file)
                error = nil
            } catch {
                self.error = "\(error)"
            }
        }
    }

    private func chooseCloneDir() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: settings.value.defaultCloneDir)
        if panel.runModal() == .OK, let url = panel.url { settings.value.defaultCloneDir = url.path }
    }
}

struct ToolsSettings: View {
    @Bindable private var settings = AppSettings.shared
    private var mergeToolCommand: String { settings.value.mergeToolCommand }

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
            Picker("Preset", selection: $settings.value.mergeToolCommand) {
                ForEach(Preset.allCases) { preset in
                    Text(preset.title).tag(preset.rawValue)
                }
                if !Preset.allCases.contains(where: { $0.rawValue == mergeToolCommand }) {
                    Text("Custom").tag(mergeToolCommand)
                }
            }

            TextField("Command", text: $settings.value.mergeToolCommand, prompt: Text("Leave empty to use git merge.guitool"))
        } header: {
            Text("External Merge Tool")
        } footer: {
            Text("Supports $BASE, $LOCAL, $REMOTE, and $MERGED placeholders.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        Section("Open In") {
            appPicker("Terminal", selection: $settings.value.terminal, apps: AppPreferences.terminals)
            appPicker("Editor", selection: $settings.value.editor, apps: AppPreferences.editors, none: "None")
        }
    }

    /// Lists only installed apps, plus the saved one so a missing app stays visible.
    private func appPicker(_ title: String, selection: Binding<String>, apps: [String], none: String? = nil) -> some View {
        let installed = apps.filter(Self.isInstalled)
        let shown = installed.contains(selection.wrappedValue) || selection.wrappedValue.isEmpty ? installed : installed + [selection.wrappedValue]
        return Picker(title, selection: selection) {
            if let none { Text(none).tag("") }
            ForEach(shown, id: \.self) { Text($0).tag($0) }
        }
    }

    static func isInstalled(_ app: String) -> Bool {
        ["/Applications", "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"].contains {
            FileManager.default.fileExists(atPath: "\($0)/\(app).app")
        }
    }
}
