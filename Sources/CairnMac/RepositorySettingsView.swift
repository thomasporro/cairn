import GitCore
import SwiftUI

/// Settings > Repositories: every repository Cairn knows, open ones first.
struct RepositoriesSettings: View {
    let open: [URL]
    let recent: [(entry: RepositoryEntry, exists: Bool)]
    let launcher: LauncherModel

    var body: some View {
        let openPaths = Set(open.map(\.path))
        let recentRows = recent.filter { !openPaths.contains($0.entry.path) }

        Form {
            if !open.isEmpty {
                Section {
                    ForEach(open, id: \.path) { url in
                        row(name: url.lastPathComponent, url: url, exists: true)
                    }
                } header: {
                    Text("Open")
                        .zoomedSectionHeader()
                }
            }
            if !recentRows.isEmpty {
                Section {
                    ForEach(recentRows, id: \.entry.path) { item in
                        row(name: item.entry.name, url: item.entry.url, exists: item.exists)
                    }
                } header: {
                    Text("Recent")
                        .zoomedSectionHeader()
                }
            }
            if open.isEmpty, recentRows.isEmpty {
                ContentUnavailableView("No Repositories", systemImage: "folder",
                                       description: Text("Repositories you open in Cairn are listed here."))
                                           .zoomedEmptyState()
            }
        }
        .formStyle(.grouped)
    }

    private func row(name: String, url: URL, exists: Bool) -> some View {
        SettingsRouteLink(route: .repository(RepositorySettingsModel(url: url, name: name, launcher: launcher))) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                Text(exists ? (url.path as NSString).abbreviatingWithTildeInPath : "Folder not found")
                    .font(.scaled(.caption))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .help(url.path)
        }
        .disabled(!exists)
    }
}

/// A row that opens a page one level deeper.
private struct SettingsRouteLink<Label: View>: View {
    let route: SettingsRoute
    @ViewBuilder let label: Label
    @Environment(LauncherModel.self) private var launcher

    var body: some View {
        Button { launcher.settingsPath.append(route) } label: {
            HStack(spacing: Space.sm) {
                label.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.scaled(.caption).weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// The pages behind a row of the list.
struct SettingsRouteView: View {
    let route: SettingsRoute

    var body: some View {
        switch route {
        case .repository(let model): RepositorySettingsView(model: model)
        case .issueTrackers(let model): IssueTrackerEditor(model: model)
        case .templates(let model): CommitTemplatesEditor(model: model)
        }
    }
}

private struct SettingsErrorSection: View {
    let message: String?

    var body: some View {
        if let message {
            Section {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(SemanticColor.error)
                    .textSelection(.enabled)
            }
        }
    }
}

/// One repository: identity, signing, fetch and network, with issue trackers and templates a level deeper.
private struct RepositorySettingsView: View {
    @Bindable var model: RepositorySettingsModel
    private enum Field { case name, email, signingKey, proxy }
    @FocusState private var focus: Field?

    var body: some View {
        SettingsForm(isReady: model.isLoaded) {
            SettingsErrorSection(message: model.errorMessage)
            RepositoryAccountSection(model: model)
            Section {
                TextField(SettingsItem.repositoryUserName.title, text: $model.config.userName, prompt: prompt(model.inherited.userName))
                    .focused($focus, equals: .name)
                    .settingsItem(.repositoryUserName)
                TextField(SettingsItem.repositoryEmail.title, text: $model.config.userEmail, prompt: prompt(model.inherited.userEmail))
                    .focused($focus, equals: .email)
                    .settingsItem(.repositoryEmail)
            } header: {
                Text("Identity")
                    .zoomedSectionHeader()
            }
            Section {
                overridePicker(.signCommits, \.gpgSignCommits)
                overridePicker(.signTags, \.gpgSignTags)
                TextField(SettingsItem.signingKey.title, text: $model.config.signingKey, prompt: prompt(""))
                    .focused($focus, equals: .signingKey)
                    .settingsItem(.signingKey)
            } header: {
                Text("Signing")
                    .zoomedSectionHeader()
            }
            fetch
            Section {
                TextField(SettingsItem.httpProxy.title, text: $model.config.httpProxy, prompt: Text("http://127.0.0.1:9090"))
                    .focused($focus, equals: .proxy)
                    .settingsItem(.httpProxy)
                overridePicker(.pruneOnFetch, \.pruneOnFetch)
            } header: {
                Text("Network")
                    .zoomedSectionHeader()
            }
            Section {
                SettingsRouteLink(route: .issueTrackers(model)) {
                    LabeledContent(SettingsItem.issueTrackers.title, value: count(model.rules.count, "rule"))
                }
                .settingsItem(.issueTrackers)
                SettingsRouteLink(route: .templates(model)) {
                    LabeledContent(SettingsItem.commitTemplates.title, value: count(model.templates.count, "template"))
                }
                .settingsItem(.commitTemplates)
            }
        }
        .disabled(!model.isLoaded)
        .navigationTitle(model.name)
        .task(id: model.isOpen) { await model.load() }
        .onSubmit { model.saveConfig() }
        .onChange(of: focus) { model.saveConfig() }
        .onDisappear { model.saveConfig() }
        .noInitialFocus()
    }

    private var fetch: some View {
        Section {
            Toggle(SettingsItem.skipFetchSheet.title, isOn: Binding(
                get: { model.savedFetch != nil },
                set: { model.setSavedFetch($0 ? model.defaultFetch : nil) }
            ))
            .settingsItem(.skipFetchSheet)
            .zoomedFormSwitch(SettingsItem.skipFetchSheet.title)
            if let options = model.savedFetch {
                Picker("Fetch From", selection: binding(options, \.remote)) {
                    Text("All Remotes").tag(String?.none)
                    Divider()
                    ForEach(model.remotes) { Text($0.name).tag(String?.some($0.name)) }
                }
                .zoomedFormPicker("Fetch From")
                Toggle("Prune deleted remote branches", isOn: binding(options, \.prune))
                    .zoomedFormSwitch("Prune deleted remote branches")
                Toggle("Don’t fetch tags", isOn: binding(options, \.noTags))
                    .zoomedFormSwitch("Don’t fetch tags")
            }
        } header: {
            Text("Fetch")
                .zoomedSectionHeader()
        } footer: {
            Text("When skipped, Fetch runs right away with these options instead of asking.")
                .font(.scaled(.caption))
                .foregroundStyle(.secondary)
        }
    }

    private func binding<Value>(_ options: FetchOptions, _ key: WritableKeyPath<FetchOptions, Value>) -> Binding<Value> {
        Binding(get: { options[keyPath: key] }, set: { value in
            var changed = options
            changed[keyPath: key] = value
            model.setSavedFetch(changed)
        })
    }

    private func prompt(_ inherited: String) -> Text { Text(inherited.isEmpty ? "Use global setting" : inherited) }

    private func count(_ count: Int, _ noun: String) -> String {
        count == 0 ? "None" : "\(count) \(noun)\(count == 1 ? "" : "s")"
    }

    private func overridePicker(_ item: SettingsItem, _ key: WritableKeyPath<RepositoryConfig, Bool?>) -> some View {
        Picker(item.title, selection: Binding(
            get: { model.config[keyPath: key] },
            set: { model.config[keyPath: key] = $0; model.saveConfig() }
        )) {
            Text("Use Global Setting (\(model.inherited[keyPath: key] == true ? "On" : "Off"))").tag(Bool?.none)
            Divider()
            Text("On").tag(Bool?.some(true))
            Text("Off").tag(Bool?.some(false))
        }
        .settingsItem(item)
        .zoomedFormPicker(item.title)
    }
}

/// Which account signs in, one menu for each host the remotes are on.
private struct RepositoryAccountSection: View {
    let model: RepositorySettingsModel
    @Environment(LauncherModel.self) private var launcher
    private var accounts: [HostingAccount] { HostingAccountsModel.shared.accounts }

    var body: some View {
        let hosts = model.accountHosts
        if !hosts.isEmpty {
            Section {
                ForEach(hosts, id: \.host) { row(host: $0.host, address: $0.address, isFirst: $0.host == hosts[0].host, isOnly: hosts.count == 1) }
            } header: {
                Text("Account")
                    .zoomedSectionHeader()
            }
        }
    }

    @ViewBuilder
    private func row(host: String, address: String, isFirst: Bool, isOnly: Bool) -> some View {
        let onHost = accounts.filter { $0.covers(host: host) }
        let automatic = HostingAccount.match(accounts, address: address)
        let title = isOnly ? SettingsItem.repositoryAccount.title : host
        let choice = validChoice(host: host, onHost: onHost)
        Picker(title, selection: Binding(get: { choice }, set: { model.setAccount($0, host: host) })) {
            Text(automaticTitle(automatic)).tag(AccountChoice?.none)
            Divider()
            ForEach(onHost) { Text($0.label).tag(AccountChoice?.some(.account($0.id))) }
            Text("Git’s Saved Credentials").tag(AccountChoice?.some(.savedCredentials))
        }
        .zoomedFormPicker(title)
        .modifier(FirstSettingsItem(isFirst: isFirst))
        if choice == nil, case .several = automatic {
            Label("Several accounts match. Choose one.", systemImage: "exclamationmark.triangle.fill")
                .font(.scaled(.caption))
                .foregroundStyle(SemanticColor.warning)
        } else if onHost.isEmpty {
            LabeledContent("No account for \(host)") {
                Button("Add Account…") { launcher.editAccount(AccountEditor(existing: nil, draft: draft(host: host, address: address))) }
                    .controlSize(.small)
            }
        }
    }

    /// A choice of an account that is gone counts as Automatic, as it does for git.
    private func validChoice(host: String, onHost: [HostingAccount]) -> AccountChoice? {
        guard let choice = model.accountChoices[host] else { return nil }
        if case .account(let id) = choice, !onHost.contains(where: { $0.id == id }) { return nil }
        return choice
    }

    private func automaticTitle(_ match: AccountMatch) -> String {
        switch match {
        case .account(let account): "Automatic: \(account.label)"
        case .several: "Automatic: ask"
        case .none: "Automatic: Git’s Saved Credentials"
        }
    }

    private func draft(host: String, address: String) -> HostingAccount {
        let context = GitHostingService.hostingContext(for: address)
        return HostingAccount(
            provider: context?.provider ?? .gitea, host: context?.provider == .azureDevOps ? nil : host, organization: context?.organization ?? ""
        )
    }
}

/// The search in Settings points at one row, the first.
private struct FirstSettingsItem: ViewModifier {
    let isFirst: Bool

    func body(content: Content) -> some View {
        if isFirst { content.settingsItem(.repositoryAccount) } else { content }
    }
}

private struct CommitTemplatesEditor: View {
    let model: RepositorySettingsModel
    @State private var templates: [CommitTemplate]
    @State private var selected: CommitTemplate.ID?
    @State private var isConfirmingRemove = false

    init(model: RepositorySettingsModel) {
        self.model = model
        _templates = State(initialValue: model.templates)
        _selected = State(initialValue: model.templates.first?.id)
    }

    var body: some View {
        HStack(alignment: .top, spacing: Space.md) {
            VStack(spacing: 0) {
                List(templates, selection: $selected) { template in Group {
                    Text(template.name).tag(template.id)
                }.zoomedListRows() }
                .listStyle(.bordered)
                HStack(spacing: Space.xs) {
                    Button("Add Template", systemImage: "plus") {
                        let template = CommitTemplate(name: "New Template", content: "${branch_name}: ")
                        templates.append(template)
                        selected = template.id
                    }
                    .help("Add a commit template")
                    Button("Remove Template", systemImage: "minus") { isConfirmingRemove = true }
                        .disabled(selected == nil)
                        .help("Remove the selected template")
                    Spacer()
                }
                .labelStyle(.iconOnly)
                .zoomedButtonStyle(.borderless)
                .padding(.top, Space.xs)
            }
            .frame(width: Layout.sidebarMin)

            if let index = templates.firstIndex(where: { $0.id == selected }) {
                VStack(alignment: .leading, spacing: Space.sm) {
                    TextField("Name", text: $templates[index].name)
                        .textFieldStyle(.roundedBorder)
                    TextEditor(text: $templates[index].content)
                        .font(AppSettings.shared.codeFont)
                        .scrollContentBackground(.hidden)
                        .padding(Space.xs)
                        .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous).strokeBorder(Surface.hairline, lineWidth: 1))
                    Text("Variables: ${branch_name}, ${files_num}, ${files}, ${pure_files}")
                        .font(.scaled(.caption))
                        .foregroundStyle(.secondary)
                }
            } else {
                ContentUnavailableView("No Template Selected", systemImage: "text.badge.plus",
                                       description: Text("Templates fill the commit message from Local Changes."))
                                           .zoomedEmptyState()
            }
        }
        .padding(Space.xl)
        .navigationTitle("Commit Templates")
        .navigationSubtitle(model.name)
        .noInitialFocus()
        .task(id: templates) {
            // Wait for a pause in typing before writing the file.
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { model.setTemplates(templates) }
        }
        .onDisappear { model.setTemplates(templates) }
        .confirmationDialog(
            "Remove “\(templates.first { $0.id == selected }?.name ?? "")”?", isPresented: $isConfirmingRemove
        ) {
            Button("Remove Template", role: .destructive) {
                templates.removeAll { $0.id == selected }
                selected = templates.first?.id
            }
        } message: {
            Text("You can’t undo this.")
        }
    }
}

/// Issue tracker rules: local ones are editable; rules from a committed `.issuetracker` file are shown read-only.
private struct IssueTrackerEditor: View {
    let model: RepositorySettingsModel
    @State private var ruleToRemove: IssueTrackerRule?
    @State private var name = ""
    @State private var regex = ""
    @State private var urlTemplate = ""

    private var rules: [IssueTrackerRule] { model.rules }

    private static let presets: [(String, String, String)] = [
        ("GitHub", "#(\\d+)", "https://github.com/OWNER/REPO/issues/$1"),
        ("AzureDevOps", "#(\\d+)", "https://dev.azure.com/ORG/PROJECT/_workitems/edit/$1"),
        ("GitLab", "#(\\d+)", "https://gitlab.com/OWNER/REPO/-/issues/$1"),
        ("Bitbucket", "#(\\d+)", "https://bitbucket.org/WORKSPACE/REPO/issues/$1"),
        ("Codeberg", "#(\\d+)", "https://codeberg.org/OWNER/REPO/issues/$1"),
        ("Gitea", "#(\\d+)", "https://gitea.org/OWNER/REPO/issues/$1"),
        ("Jira", "PROJ-(\\d+)", "https://jira.example.com/browse/PROJ-$1"),
    ]

    private var canAdd: Bool {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return !trimmed.isEmpty && !regex.isEmpty && !urlTemplate.isEmpty
            && (try? Regex(regex)) != nil
            && !trimmed.contains(where: { $0 == "." || $0.isWhitespace })
            && !rules.contains { $0.name == trimmed && !$0.isShared }
    }

    var body: some View {
        Form {
            SettingsErrorSection(message: model.errorMessage)
            Section {
                if rules.isEmpty {
                    Text("No rules. Matches in commit messages become links.")
                        .foregroundStyle(.secondary)
                }
                ForEach(rules, id: \.self) { rule in
                    HStack(spacing: Space.sm) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rule.name + (rule.isShared ? " (shared)" : ""))
                            Text("\(rule.regexString) → \(rule.urlTemplate)")
                                .font(.scaled(.caption))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        if !rule.isShared {
                            Button("Remove", systemImage: "trash") { ruleToRemove = rule }
                                .labelStyle(.iconOnly)
                                .zoomedButtonStyle(.borderless)
                                .help("Remove rule \(rule.name)")
                        }
                    }
                }
            } header: {
                Text("Rules")
                    .zoomedSectionHeader()
            }
            Section {
                TextField("Name", text: $name, prompt: Text("GitHub"))
                TextField("Regex", text: $regex, prompt: Text("#(\\d+)"))
                TextField("URL", text: $urlTemplate, prompt: Text("https://github.com/OWNER/REPO/issues/$1"))
                HStack {
                    Menu {
                        ForEach(Self.presets, id: \.0) { preset in
                            Button(preset.0) { (name, regex, urlTemplate) = preset }
                        }
                    } label: { ZoomedControlLabel(title: "Presets") }
                    .fixedSize()
                    Spacer()
                    Button("Add Rule") {
                        model.addRule(IssueTrackerRule(name: name.trimmingCharacters(in: .whitespaces), regexString: regex, urlTemplate: urlTemplate))
                        (name, regex, urlTemplate) = ("", "", "")
                    }
                    .disabled(!canAdd)
                }
            } header: {
                Text("New Rule")
                    .zoomedSectionHeader()
            } footer: {
                Text("$1, $2… in the URL are replaced by the regex groups.")
                    .font(.scaled(.caption))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Issue Trackers")
        .navigationSubtitle(model.name)
        .noInitialFocus()
        .confirmationDialog(
            "Remove “\(ruleToRemove?.name ?? "")”?",
            isPresented: Binding(get: { ruleToRemove != nil }, set: { if !$0 { ruleToRemove = nil } }),
            presenting: ruleToRemove
        ) { rule in
            Button("Remove Rule", role: .destructive) { model.removeRule(rule) }
        } message: { _ in
            Text("You can’t undo this.")
        }
    }
}
