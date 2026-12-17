import AppKit
import GitCore
import SwiftUI

/// The Settings window (Command-Comma), styled like macOS System Settings with a
/// floating sidebar on the left and a grouped Form detail pane on the right.
struct SettingsView: View {
    @Bindable var launcher: LauncherModel

    private var selection: Binding<SettingsTab?> {
        Binding(
            get: { launcher.settingsTab },
            set: { if let tab = $0 { launcher.showSettings(tab) } }
        )
    }

    var body: some View {
        NavigationSplitView {
            List(selection: selection) {
                Section { ForEach(SettingsTab.allCases.filter { $0 != .repositories }, content: row) }
                Section { row(.repositories) }
            }
            .navigationSplitViewColumnWidth(
                min: Layout.settingsSidebarWidth,
                ideal: Layout.settingsSidebarWidth,
                max: Layout.settingsSidebarWidth
            )
            .toolbar(removing: .sidebarToggle)
        } detail: {
            NavigationStack(path: $launcher.settingsPath) {
                Group {
                    switch launcher.settingsTab {
                    case .general: Form { GeneralSettings() }
                    case .appearance: Form { AppearanceSettings() }
                    case .git: Form { GitSettings() }
                    case .accounts: Form { AccountsSettings() }
                    case .tools: Form { ToolsSettings() }
                    case .repositories: RepositoriesSettings(launcher: launcher)
                    }
                }
                .formStyle(.grouped)
                .navigationTitle(launcher.settingsTab.title)
                .navigationDestination(for: SettingsRoute.self) { SettingsRouteView(route: $0) }
            }
        }
        .frame(width: Layout.settingsWindowWidth, height: Layout.settingsWindowHeight)
        .noInitialFocus()
        .background(UnifiedToolbar())
    }

    private func row(_ tab: SettingsTab) -> some View {
        HStack(spacing: Space.sm) {
            Image(systemName: tab.symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: Layout.settingsIconBadgeSize, height: Layout.settingsIconBadgeSize)
                .background(tab.badgeColor.gradient, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
            Text(tab.title)
        }
        .tag(tab)
    }
}

/// A Settings scene puts toolbar items on a second, centered row and ignores `.windowToolbarStyle`.
/// This keeps Back and search beside the title, like System Settings.
private struct UnifiedToolbar: NSViewRepresentable {
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ probe: Probe, context: Context) {}

    final class Probe: NSView {
        private var observation: NSKeyValueObservation?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // SwiftUI sets its own style again when the toolbar changes.
            observation = window?.observe(\.toolbarStyle, options: .initial) { window, _ in
                MainActor.assumeIsolated {
                    if window.toolbarStyle != .unified { window.toolbarStyle = .unified }
                }
            }
        }
    }
}

/// The Settings tabs. Snapshot mode walks through every case.
enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case appearance
    case git
    case accounts
    case tools
    case repositories

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .git: "Git"
        case .accounts: "Accounts"
        case .tools: "Tools"
        case .repositories: "Repositories"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .appearance: "paintpalette.fill"
        case .git: "point.3.connected.trianglepath.dotted"
        case .accounts: "person.crop.circle.fill"
        case .tools: "wrench.and.screwdriver.fill"
        case .repositories: "folder.fill"
        }
    }

    var badgeColor: Color {
        switch self {
        case .general: .gray
        case .appearance: .indigo
        case .git: .orange
        case .accounts: .blue
        case .tools: .teal
        case .repositories: .brown
        }
    }
}

/// Settings > General: sidebar behavior, command line tool (`cairn`), and deep-link info.
struct GeneralSettings: View {
    @Bindable private var settings = AppSettings.shared
    @State private var bundledBinaryURL: URL?
    @State private var installStatus: CLIInstallStatus?
    @State private var customDirectory: URL?
    @State private var errorMessage: String?
    @State private var manualCommand: String?

    private var installedLinkURL: URL? {
        switch installStatus {
        case .installed(let link, _), .installedElsewhere(let link, _):
            return link
        case .conflict, .notInstalled, nil:
            return nil
        }
    }

    var body: some View {
        Section {
            Toggle(
                "Keep checked-out branch visible when collapsing folders",
                isOn: $settings.value.keepCurrentBranchVisibleInCollapsedFolders
            )
        } header: {
            Text("Sidebar")
        } footer: {
            Text("When enabled, collapsing a branch folder hides sibling branches while keeping the checked-out branch visible.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        Section {
            Toggle(
                "Use compact branch names in commit graph",
                isOn: $settings.value.useCompactBranchNamesInGraph
            )
        } header: {
            Text("Commit Graph")
        } footer: {
            Text("Combines a local branch and its matching remote branches on the same commit into a single badge.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        Section {
            LabeledContent("Status") {
                statusLabel
            }

            if let linkURL = installedLinkURL {
                LabeledContent("Location") {
                    Text(linkURL.path)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(linkURL.path)
                }
            }

            LabeledContent("Action") {
                HStack(spacing: Space.sm) {
                    Button("Install CLI Tool…", action: installCLI)
                        .disabled(bundledBinaryURL == nil)
                        .help("Choose a folder on your PATH to create the cairn symlink")

                    if installedLinkURL != nil {
                        Button("Uninstall", role: .destructive, action: uninstallCLI)
                            .help("Remove the installed cairn symlink")
                    }
                }
            }

            if let errorMessage {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(SemanticColor.error)
                    if let manualCommand {
                        HStack(spacing: Space.sm) {
                            Text(manualCommand)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(manualCommand)
                            Button("Copy Command") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(manualCommand, forType: .string)
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }
        } header: {
            Text("Command Line Tool (cairn)")
        } footer: {
            Text("Run cairn [path] in Terminal to open a repository in Cairn, or open cairn://open?path=… links.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .onAppear(perform: refreshStatus)
    }

    @ViewBuilder
    private var statusLabel: some View {
        if bundledBinaryURL == nil {
            Text("Unavailable (launch Cairn.app)")
                .foregroundStyle(.secondary)
        } else {
            switch installStatus {
            case .installed:
                Label("Installed", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(SemanticColor.added)
            case .installedElsewhere:
                Label("Installed (Other Copy)", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(SemanticColor.warning)
            case .conflict(let existing):
                Label("Conflict at \(existing.lastPathComponent)", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(SemanticColor.warning)
            case .notInstalled, nil:
                Text("Not installed")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func refreshStatus() {
        bundledBinaryURL = CLIInstaller.bundledBinaryURL(forMainExecutable: Bundle.main.executableURL)
        guard let binary = bundledBinaryURL else {
            installStatus = nil
            return
        }
        var searchDirs = CLIInstaller.defaultSearchDirectories()
        if let customDirectory, !searchDirs.contains(customDirectory) {
            searchDirs.insert(customDirectory, at: 0)
        }
        installStatus = CLIInstaller.detect(in: searchDirs, expectedTarget: binary)
            ?? .notInstalled(expectedURL: searchDirs[0].appendingPathComponent(CLIInstaller.binaryName))
    }

    private func installCLI() {
        guard let binary = bundledBinaryURL else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.showsHiddenFiles = true
        panel.prompt = "Install"
        panel.message = "Choose a folder on your PATH (such as ~/.local/bin or /usr/local/bin) for the cairn command."
        panel.directoryURL = preferredInstallDirectory()

        guard panel.runModal() == .OK, let directory = panel.url else { return }
        do {
            _ = try CLIInstaller.install(binaryURL: binary, into: directory)
            customDirectory = directory
            errorMessage = nil
            manualCommand = nil
            refreshStatus()
        } catch let error as CLIInstallError {
            errorMessage = error.localizedDescription
            if case .permissionDenied(_, let command) = error {
                manualCommand = command
            } else {
                manualCommand = nil
            }
        } catch {
            errorMessage = error.localizedDescription
            manualCommand = nil
        }
    }

    private func uninstallCLI() {
        guard let linkURL = installedLinkURL else { return }
        let directory = linkURL.deletingLastPathComponent()
        do {
            try CLIInstaller.uninstall(from: directory)
            errorMessage = nil
            manualCommand = nil
            refreshStatus()
        } catch let error as CLIInstallError {
            errorMessage = error.localizedDescription
            if case .permissionDenied(_, let command) = error {
                manualCommand = command
            } else {
                manualCommand = nil
            }
        } catch {
            errorMessage = error.localizedDescription
            manualCommand = nil
        }
    }

    private func preferredInstallDirectory() -> URL {
        let fm = FileManager.default
        for dir in CLIInstaller.defaultSearchDirectories() where fm.fileExists(atPath: dir.path) {
            return dir
        }
        return fm.homeDirectoryForCurrentUser
    }
}

/// Settings > Git: global identity (`git config --global`) and the default clone folder.
struct GitSettings: View {
    @Bindable private var settings = AppSettings.shared
    @State private var userName = ""
    @State private var userEmail = ""
    /// What the config file holds, so leaving the page never rewrites values nobody edited.
    @State private var saved: (name: String, email: String)?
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
        Section {
            Picker("In the Background", selection: $settings.value.backgroundFetch) {
                Text("Check for new commits").tag(AppPreferences.BackgroundFetch.check)
                Text("Fetch new commits").tag(AppPreferences.BackgroundFetch.fetch)
                Text("Do nothing").tag(AppPreferences.BackgroundFetch.off)
            }
            Picker("Every", selection: $settings.value.backgroundFetchMinutes) {
                ForEach(AppPreferences.backgroundFetchIntervals, id: \.self) { Text("\($0) minutes").tag($0) }
            }
            .disabled(settings.value.backgroundFetch == .off)
        } header: {
            Text("Fetch")
        } footer: {
            Text("Checking downloads nothing: a dot on the Fetch button tells you there are new commits. Covers the repository you are looking at, and never asks for a password.")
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
            saved = (userName, userEmail)
        }
        .onDisappear(perform: save)
    }

    private func save() {
        guard let saved else { return }
        let (name, email, file) = (userName, userEmail, settings.globalGitConfig)
        guard saved != (name, email) else { return }
        Task {
            do {
                if name != saved.name { try await GitConfig.set("user.name", name, globalFile: file) }
                if email != saved.email { try await GitConfig.set("user.email", email, globalFile: file) }
                self.saved = (name, email)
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
