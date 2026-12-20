import AppKit
import GitCore
import SwiftUI

/// The Settings window (Command-Comma), styled like macOS System Settings: search and pages in a
/// floating sidebar on the left, a grouped Form on the right.
struct SettingsView: View {
    @Bindable var launcher: LauncherModel
    @State private var recent: [(entry: RepositoryEntry, exists: Bool)] = []
    @FocusState private var isSearchFocused: Bool

    private var search: SettingsSearch { launcher.settingsSearch }
    private var open: [URL] { launcher.pages.compactMap(\.url) }

    private var selection: Binding<SettingsRow?> {
        Binding(
            get: { search.isActive ? search.selected : .page(launcher.settingsTab) },
            set: { if let row = $0 { launcher.selectSettingsRow(row) } }
        )
    }

    var body: some View {
        let results = search.isActive ? results : []
        NavigationSplitView {
            List(selection: selection) { Group {
                if search.isActive {
                    ForEach(results, id: \.self, content: resultRow)
                } else {
                    ForEach([SettingsTab.appearance, .git, .repositories, .tools, .keyboardShortcuts], content: pageRow)
                }
            }.zoomedListRows(sidebar: true) }
            .overlay {
                if search.isActive, results.isEmpty { ContentUnavailableView.search(text: search.query).zoomedEmptyState() }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                // A second list so About and Report a Bug stay at the bottom and keep the sidebar's selection look.
                if !search.isActive {
                    List(selection: selection) { Group { ForEach([SettingsTab.about, .reportBug], content: pageRow) }.zoomedListRows(sidebar: true) }
                        .scrollDisabled(true)
                        .frame(height: Layout.settingsFooterHeight)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                SidebarSearchField(
                    prompt: "Search", text: Bindable(search).query, focus: $isSearchFocused, shortcut: "⌘F",
                    help: "Search settings and repositories", label: "Settings search"
                )
                .onSubmit { if let first = results.first { launcher.selectSettingsRow(first) } }
            }
            .navigationSplitViewColumnWidth(
                min: Layout.settingsSidebarWidth,
                ideal: Layout.settingsSidebarWidth,
                max: Layout.settingsSidebarWidth
            )
            .toolbar(removing: .sidebarToggle)
        } detail: {
            // Not a NavigationStack: in a split view SwiftUI empties it whenever the sidebar selection
            // changes, so a second result in the same repository would land on the list.
            detail
                .id(launcher.settingsPath.last)
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        if !launcher.settingsPath.isEmpty {
                            Button("Back", systemImage: "chevron.backward") { launcher.settingsPath.removeLast() }
                                .keyboardShortcut(KeyLayout.shortcut("[", .command))
                                .toolbarSystemSize()
                                .help("Go back (\(KeyLayout.label("[", .command)))")
                        }
                    }
                    // Keeps the toolbar as tall without Back, so the search field never moves.
                    ToolbarItem { Color.clear.frame(width: 1, height: Space.xxl).accessibilityHidden(true) }
                        .sharedBackgroundVisibility(.hidden)
                }
        }
        .environment(launcher)
        .environment(search)
        // Resizable from the size it opens at.
        .frame(
            minWidth: Layout.settingsWindowWidth, idealWidth: Layout.settingsWindowWidth, maxWidth: .infinity,
            minHeight: Layout.settingsWindowHeight, idealHeight: Layout.settingsWindowHeight, maxHeight: .infinity
        )
        .noInitialFocus()
        .background(UnifiedToolbar())
        .background {
            Button("Search Settings") { isSearchFocused = true }
                .keyboardShortcut("f")
                .opacity(0)
                .accessibilityHidden(true)
        }
        .onChange(of: search.isActive) { if search.isActive { launcher.beginSettingsSearch() } }
        .task(id: open.map(\.path) + [launcher.settingsTab.rawValue, "\(search.isActive)"]) {
            recent = launcher.active.recentStore.load().map { ($0, $0.exists) }
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let route = launcher.settingsPath.last {
            SettingsRouteView(route: route)
        } else {
            Group {
                switch launcher.settingsTab {
                case .appearance: SettingsForm { AppearanceSettings() }
                case .keyboardShortcuts: SettingsForm { KeyboardShortcutsSettings() }
                case .git: SettingsForm { GitSettings() }
                case .tools: SettingsForm { ToolsSettings() }
                case .repositories: RepositoriesSettings(open: open, recent: recent, launcher: launcher)
                case .about: SettingsForm { AboutSettings() }
                case .reportBug: SettingsForm { BugReportSettings() }
                }
            }
            .navigationTitle(launcher.settingsTab.title)
        }
    }

    /// Pages, then settings, then repositories: open ones first.
    private var results: [SettingsRow] {
        let query = search.query.trimmingCharacters(in: .whitespaces)
        let openPaths = open.map(\.path)
        let recentPaths = recent.filter(\.exists).map(\.entry.path).filter { !openPaths.contains($0) }
        return SettingsTab.allCases.filter { PaletteFilter.matches(query, $0.title) }.map(SettingsRow.page)
            + SettingsItem.allCases.filter { $0.matches(query) }.map(SettingsRow.setting)
            + (openPaths + recentPaths).filter { PaletteFilter.matches(query, name(of: $0), $0) }.map(SettingsRow.repository)
    }

    private func name(of path: String) -> String {
        recent.first { $0.entry.path == path }?.entry.name ?? (path as NSString).lastPathComponent
    }

    private func pageRow(_ tab: SettingsTab) -> some View {
        HStack(spacing: Space.sm) {
            badge(tab)
            Text(tab.title)
        }
        .tag(SettingsRow.page(tab))
    }

    @ViewBuilder
    private func resultRow(_ row: SettingsRow) -> some View {
        switch row {
        case .page(let tab):
            pageRow(tab)
        case .setting(let item):
            let page = item.page == .repositories ? search.repository?.name ?? item.page.title : item.page.title
            resultRow(row, badge: item.page, title: item.title,
                      detail: item.section == item.title ? page : "\(page) › \(item.section)")
        case .repository(let path):
            resultRow(row, badge: .repositories, title: name(of: path), detail: (path as NSString).abbreviatingWithTildeInPath)
        }
    }

    private func resultRow(_ row: SettingsRow, badge tab: SettingsTab, title: String, detail: String) -> some View {
        HStack(spacing: Space.sm) {
            badge(tab)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).lineLimit(2)
                Text(detail)
                    .font(.scaled(.caption))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
        .help("\(title)\n\(detail)")
        .accessibilityElement(children: .combine)
        // The list says nothing when you click the selected row: point at the setting again.
        .simultaneousGesture(TapGesture().onEnded { if search.selected == row { launcher.selectSettingsRow(row) } })
        .tag(row)
    }

    private func badge(_ tab: SettingsTab) -> some View {
        Image(systemName: tab.symbol)
            .font(.scaled(.caption).weight(.semibold))
            .foregroundStyle(.white)
            .frame(width: Layout.settingsIconBadgeSize, height: Layout.settingsIconBadgeSize)
            .background(tab.badgeColor.gradient, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A Settings scene puts toolbar items on a second, centered row and ignores `.windowToolbarStyle`.
/// This keeps Back and search beside the title, like System Settings, and lets the window resize.
private struct UnifiedToolbar: NSViewRepresentable {
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ probe: Probe, context: Context) {}

    final class Probe: NSView {
        private var observation: NSKeyValueObservation?
        private var resizable: NSKeyValueObservation?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // SwiftUI sets its own style again when the toolbar changes.
            observation = window?.observe(\.toolbarStyle, options: .initial) { window, _ in
                MainActor.assumeIsolated {
                    if window.toolbarStyle != .unified { window.toolbarStyle = .unified }
                }
            }
            // A Settings window never resizes, whatever its content allows, and SwiftUI takes the flag off again.
            resizable = window?.observe(\.styleMask, options: .initial) { window, _ in
                MainActor.assumeIsolated {
                    if !window.styleMask.contains(.resizable) { window.styleMask.insert(.resizable) }
                }
            }
        }
    }
}

/// The Settings tabs. Snapshot mode walks through every case.
enum SettingsTab: String, CaseIterable, Identifiable {
    case appearance
    case git
    case repositories
    case tools
    case keyboardShortcuts
    case about
    case reportBug

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appearance: "Appearance"
        case .keyboardShortcuts: "Keyboard Shortcuts"
        case .git: "Git"
        case .tools: "Tools"
        case .repositories: "Repositories"
        case .about: "About"
        case .reportBug: "Report a Bug"
        }
    }

    var symbol: String {
        switch self {
        case .appearance: "paintpalette.fill"
        case .keyboardShortcuts: "keyboard.fill"
        case .git: "point.3.connected.trianglepath.dotted"
        case .tools: "wrench.and.screwdriver.fill"
        case .repositories: "folder.fill"
        case .about: "info.circle.fill"
        case .reportBug: "ladybug.fill"
        }
    }

    var badgeColor: Color {
        switch self {
        case .appearance: .indigo
        case .keyboardShortcuts: .blue
        case .git: .orange
        case .tools: .teal
        case .repositories: .brown
        case .about: .gray
        case .reportBug: .red
        }
    }
}

/// Settings > Tools: the command line tool (`cairn`) and deep-link info.
private struct CommandLineToolSettings: View {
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
            LabeledContent("Status") {
                statusLabel
            }
            .settingsItem(.commandLineTool)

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
                        .font(.scaled(.caption))
                        .foregroundStyle(SemanticColor.error)
                    if let manualCommand {
                        HStack(spacing: Space.sm) {
                            Text(manualCommand)
                                .font(.scaled(.caption).monospaced())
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
                .zoomedSectionHeader()
        } footer: {
            Text("Run cairn [path] in Terminal to open a repository in Cairn, or open cairn://open?path=… links.")
                .font(.scaled(.caption))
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

/// Settings > Git: global identity (`git config --global`) hosting accounts, fetch and the default clone folder.
struct GitSettings: View {
    @Bindable private var settings = AppSettings.shared
    @State private var userName = ""
    @State private var userEmail = ""
    /// What the config file holds, so leaving the page never rewrites values nobody edited.
    @State private var saved: (name: String, email: String)?
    @State private var error: String?

    var body: some View {
        Section {
            TextField(SettingsItem.userName.title, text: $userName, prompt: Text("Your Name"))
                .onSubmit(save)
                .settingsItem(.userName)
            TextField(SettingsItem.email.title, text: $userEmail, prompt: Text("you@example.com"))
                .onSubmit(save)
                .settingsItem(.email)
            if let error {
                Text(error).font(.scaled(.caption)).foregroundStyle(SemanticColor.error)
            }
        } header: {
            Text("Identity")
                .zoomedSectionHeader()
        } footer: {
            Text("Saved to your global git config. Repositories can override it.")
                .font(.scaled(.caption))
                .foregroundStyle(.secondary)
        }
        AccountsSettings()
        Section {
            Picker(SettingsItem.backgroundFetch.title, selection: $settings.value.backgroundFetch) {
                Text("Check for new commits").tag(AppPreferences.BackgroundFetch.check)
                Text("Fetch new commits").tag(AppPreferences.BackgroundFetch.fetch)
                Text("Do nothing").tag(AppPreferences.BackgroundFetch.off)
            }
            .settingsItem(.backgroundFetch)
            .zoomedFormPicker(SettingsItem.backgroundFetch.title)
            Picker(SettingsItem.fetchInterval.title, selection: $settings.value.backgroundFetchMinutes) {
                ForEach(AppPreferences.backgroundFetchIntervals, id: \.self) { Text("\($0) minutes").tag($0) }
            }
            .disabled(settings.value.backgroundFetch == .off)
            .settingsItem(.fetchInterval)
            .zoomedFormPicker(SettingsItem.fetchInterval.title)
        } header: {
            Text("Fetch")
                .zoomedSectionHeader()
        } footer: {
            Text("Checking downloads nothing: a dot on the Fetch button tells you there are new commits. Covers the repository you are looking at, and never asks for a password.")
                .font(.scaled(.caption))
                .foregroundStyle(.secondary)
        }
        RecoverySettings()
        Section {
            LabeledContent(SettingsItem.cloneFolder.title) {
                HStack(spacing: Space.sm) {
                    Text(settings.value.defaultCloneDir)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(settings.value.defaultCloneDir)
                    Button("Choose…", action: chooseCloneDir)
                }
            }
            .settingsItem(.cloneFolder)
        } header: {
            Text("Clone")
                .zoomedSectionHeader()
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

/// Settings > Tools: the merge tool, the apps for Open In, and the `cairn` command.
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
            Picker(SettingsItem.mergeTool.title, selection: $settings.value.mergeToolCommand) {
                ForEach(Preset.allCases) { preset in
                    Text(preset.title).tag(preset.rawValue)
                }
                if !Preset.allCases.contains(where: { $0.rawValue == mergeToolCommand }) {
                    Text("Custom").tag(mergeToolCommand)
                }
            }
            .settingsItem(.mergeTool)
            .zoomedFormPicker(SettingsItem.mergeTool.title)

            TextField(SettingsItem.mergeCommand.title, text: $settings.value.mergeToolCommand, prompt: Text("Leave empty to use git merge.guitool"))
                .settingsItem(.mergeCommand)
        } header: {
            Text("External Merge Tool")
                .zoomedSectionHeader()
        } footer: {
            Text("Supports $BASE, $LOCAL, $REMOTE, and $MERGED placeholders.")
                .font(.scaled(.caption))
                .foregroundStyle(.secondary)
        }
        Section {
            appPicker(.terminal, selection: $settings.value.terminal, apps: AppPreferences.terminals)
            appPicker(.editor, selection: $settings.value.editor, apps: AppPreferences.editors, none: "None")
        } header: {
            Text("Open In")
                .zoomedSectionHeader()
        }
        CommandLineToolSettings()
    }

    /// Lists only installed apps, plus the saved one so a missing app stays visible.
    private func appPicker(_ item: SettingsItem, selection: Binding<String>, apps: [String], none: String? = nil) -> some View {
        let installed = apps.filter(Self.isInstalled)
        let shown = installed.contains(selection.wrappedValue) || selection.wrappedValue.isEmpty ? installed : installed + [selection.wrappedValue]
        return Picker(item.title, selection: selection) {
            if let none { Text(none).tag("") }
            ForEach(shown, id: \.self) { Text($0).tag($0) }
        }
        .settingsItem(item)
        .zoomedFormPicker(item.title)
    }

    static func isInstalled(_ app: String) -> Bool {
        ["/Applications", "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"].contains {
            FileManager.default.fileExists(atPath: "\($0)/\(app).app")
        }
    }
}

/// Settings > Git > Recover Lost Work.
private struct RecoverySettings: View {
    @Bindable private var settings = AppSettings.shared
    @State private var used: Int64?
    @State private var confirmDelete = false

    var body: some View {
        Section {
            Toggle(SettingsItem.recoverLostWork.title, isOn: $settings.value.recoveryEnabled)
                .settingsItem(.recoverLostWork)
            Picker(SettingsItem.recoveryDays.title, selection: $settings.value.recoveryDays) {
                ForEach(RecoveryStore.retentionChoices, id: \.self) { Text($0 == 1 ? "1 day" : "\($0) days").tag($0) }
            }
            .disabled(!settings.value.recoveryEnabled)
            .settingsItem(.recoveryDays)
            .zoomedFormPicker(SettingsItem.recoveryDays.title)
            LabeledContent("Space Used") {
                HStack(spacing: Space.sm) {
                    Text(used.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "…")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Button("Delete All Copies…", role: .destructive) { confirmDelete = true }
                        .disabled((used ?? 0) == 0)
                        .help("Delete the saved copies of every repository")
                }
            }
        } header: {
            Text("Recover Lost Work")
                .zoomedSectionHeader()
        } footer: {
            Text(RecoveryCopy.coverage + " " + RecoveryCopy.cost)
                .font(.scaled(.caption))
                .foregroundStyle(.secondary)
        }
        .task { used = await RecoveryStore.shared.diskUsage() }
        .confirmationDialog("Delete All Saved Copies?", isPresented: $confirmDelete) {
            Button("Delete All Copies", role: .destructive) {
                Task {
                    try? await RecoveryStore.shared.deleteAll()
                    used = await RecoveryStore.shared.diskUsage()
                }
            }
        } message: {
            Text("Work you discarded in the last \(settings.value.recoveryDays) days can no longer be recovered.")
        }
    }
}
