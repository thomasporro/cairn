import GitCore
import SwiftUI

/// Settings > Repositories: every repository Cairn knows, open ones first.
struct RepositoriesSettings: View {
    let launcher: LauncherModel
    @State private var recent: [(entry: RepositoryEntry, exists: Bool)] = []
    @State private var filter = ""

    private var open: [URL] { launcher.pages.compactMap(\.url) }

    var body: some View {
        let open = open
        let openPaths = Set(open.map(\.path))
        let openRows = open.filter { matches($0.lastPathComponent, $0.path) }
        let recentRows = recent.filter { !openPaths.contains($0.entry.path) && matches($0.entry.name, $0.entry.path) }

        Form {
            if !openRows.isEmpty {
                Section("Open") {
                    ForEach(openRows, id: \.path) { url in
                        row(name: url.lastPathComponent, url: url, exists: true)
                    }
                }
            }
            if !recentRows.isEmpty {
                Section("Recent") {
                    ForEach(recentRows, id: \.entry.path) { item in
                        row(name: item.entry.name, url: item.entry.url, exists: item.exists)
                    }
                }
            }
            if openRows.isEmpty, recentRows.isEmpty {
                if filter.isEmpty {
                    ContentUnavailableView("No Repositories", systemImage: "folder",
                                           description: Text("Repositories you open in Cairn are listed here."))
                } else {
                    ContentUnavailableView.search(text: filter)
                }
            }
        }
        .formStyle(.grouped)
        .searchable(text: $filter, prompt: "Filter repositories")
        .task(id: open) {
            recent = launcher.active.recentStore.load().map { ($0, $0.exists) }
        }
    }

    private func matches(_ name: String, _ path: String) -> Bool {
        filter.isEmpty || name.localizedCaseInsensitiveContains(filter) || path.localizedCaseInsensitiveContains(filter)
    }

    private func row(name: String, url: URL, exists: Bool) -> some View {
        NavigationLink(value: SettingsRoute.repository(RepositorySettingsModel(url: url, name: name, launcher: launcher))) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                Text(exists ? (url.path as NSString).abbreviatingWithTildeInPath : "Folder not found")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .help(url.path)
        }
        .disabled(!exists)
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
        Form {
            SettingsErrorSection(message: model.errorMessage)
            Section("Identity") {
                TextField("User Name", text: $model.config.userName, prompt: prompt(model.inherited.userName))
                    .focused($focus, equals: .name)
                TextField("Email", text: $model.config.userEmail, prompt: prompt(model.inherited.userEmail))
                    .focused($focus, equals: .email)
            }
            Section("Signing") {
                overridePicker("Sign commits with GPG", \.gpgSignCommits)
                overridePicker("Sign tags with GPG", \.gpgSignTags)
                TextField("Signing Key", text: $model.config.signingKey, prompt: prompt(""))
                    .focused($focus, equals: .signingKey)
            }
            fetch
            Section("Network") {
                TextField("HTTP Proxy", text: $model.config.httpProxy, prompt: Text("http://127.0.0.1:9090"))
                    .focused($focus, equals: .proxy)
                overridePicker("Prune remote branches on fetch", \.pruneOnFetch)
            }
            Section {
                NavigationLink(value: SettingsRoute.issueTrackers(model)) {
                    LabeledContent("Issue Trackers", value: count(model.rules.count, "rule"))
                }
                NavigationLink(value: SettingsRoute.templates(model)) {
                    LabeledContent("Commit Templates", value: count(model.templates.count, "template"))
                }
            }
        }
        .formStyle(.grouped)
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
            Toggle("Skip the Fetch sheet", isOn: Binding(
                get: { model.savedFetch != nil },
                set: { model.setSavedFetch($0 ? model.defaultFetch : nil) }
            ))
            if let options = model.savedFetch {
                Picker("Fetch From", selection: binding(options, \.remote)) {
                    Text("All Remotes").tag(String?.none)
                    Divider()
                    ForEach(model.remotes) { Text($0.name).tag(String?.some($0.name)) }
                }
                Toggle("Prune deleted remote branches", isOn: binding(options, \.prune))
                Toggle("Don’t fetch tags", isOn: binding(options, \.noTags))
            }
        } header: {
            Text("Fetch")
        } footer: {
            Text("When skipped, Fetch runs right away with these options instead of asking.")
                .font(.caption)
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

    private func overridePicker(_ title: String, _ key: WritableKeyPath<RepositoryConfig, Bool?>) -> some View {
        Picker(title, selection: Binding(
            get: { model.config[keyPath: key] },
            set: { model.config[keyPath: key] = $0; model.saveConfig() }
        )) {
            Text("Use Global Setting (\(model.inherited[keyPath: key] == true ? "On" : "Off"))").tag(Bool?.none)
            Divider()
            Text("On").tag(Bool?.some(true))
            Text("Off").tag(Bool?.some(false))
        }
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
                List(templates, selection: $selected) { template in
                    Text(template.name).tag(template.id)
                }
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
                .buttonStyle(.borderless)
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
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                ContentUnavailableView("No Template Selected", systemImage: "text.badge.plus",
                                       description: Text("Templates fill the commit message from Local Changes."))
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
            Section("Rules") {
                if rules.isEmpty {
                    Text("No rules. Matches in commit messages become links.")
                        .foregroundStyle(.secondary)
                }
                ForEach(rules, id: \.self) { rule in
                    HStack(spacing: Space.sm) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rule.name + (rule.isShared ? " (shared)" : ""))
                            Text("\(rule.regexString) → \(rule.urlTemplate)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        if !rule.isShared {
                            Button("Remove", systemImage: "trash") { ruleToRemove = rule }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.borderless)
                                .help("Remove rule \(rule.name)")
                        }
                    }
                }
            }
            Section {
                TextField("Name", text: $name, prompt: Text("GitHub"))
                TextField("Regex", text: $regex, prompt: Text("#(\\d+)"))
                TextField("URL", text: $urlTemplate, prompt: Text("https://github.com/OWNER/REPO/issues/$1"))
                HStack {
                    Menu("Presets") {
                        ForEach(Self.presets, id: \.0) { preset in
                            Button(preset.0) { (name, regex, urlTemplate) = preset }
                        }
                    }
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
            } footer: {
                Text("$1, $2… in the URL are replaced by the regex groups.")
                    .font(.caption)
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
