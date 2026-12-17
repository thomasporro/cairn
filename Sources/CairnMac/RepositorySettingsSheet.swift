import GitCore
import SwiftUI

/// Repository Settings (C# `RepositoryConfigure`): local identity, signing, network, saved fetch options,
/// issue tracker rules, and commit templates. Nothing is written until Save.
struct RepositorySettingsSheet: View {
    @Bindable var model: RepoModel
    let onDismiss: () -> Void

    enum Tab: String, CaseIterable, Identifiable {
        case general = "General", fetch = "Fetch", issueTrackers = "Issue Trackers", templates = "Templates"
        var id: String { rawValue }
    }

    @State private var tab: Tab = .general
    @State private var original = RepositoryConfig()
    @State private var config = RepositoryConfig()
    @State private var globalName = ""
    @State private var globalEmail = ""
    @State private var globalSigning = false
    @State private var globalTagSigning = false
    @State private var globalPrune = false
    @State private var rules: [IssueTrackerRule] = []
    @State private var templates: [CommitTemplate] = []
    @State private var selectedTemplate: CommitTemplate.ID?
    @State private var skipsFetchSheet = false
    @State private var fetchOptions = FetchOptions()
    @State private var loaded = false
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            SheetHeader(
                title: "Repository Settings",
                subtitle: model.url?.lastPathComponent,
                symbol: "gearshape.fill"
            )
            .gridProbe("title", area: "repoSettings")

            GlassSegmentedControl(
                options: Tab.allCases,
                selection: $tab
            ) { $0.rawValue }

            Group {
                switch tab {
                case .general: general
                case .fetch: fetch
                case .issueTrackers: IssueTrackerEditor(rules: $rules)
                case .templates: templatesEditor
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .disabled(!loaded || isSaving)

            if let errorMessage {
                SheetBanner(kind: .error, message: errorMessage)
            }

            GlassEffectContainer(spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    Spacer()
                    Button("Cancel", role: .cancel, action: onDismiss)
                        .buttonStyle(.secondaryGlass)
                        .keyboardShortcut(.cancelAction)
                    Button("Save") { Task { await save() } }
                        .buttonStyle(.glassProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!loaded || isSaving)
                }
            }
            .buttonBorderShape(.capsule)
            .gridProbe("actions", area: "repoSettings")
        }
        .padding(Space.xl)
        .gridArea("repoSettings", inset: Space.xl)
        .frame(width: Layout.repoSettingsWidth, height: Layout.repoSettingsHeight)
        .task { await load() }
    }

    private var general: some View {
        Form {
            Section("Identity") {
                TextField("User Name", text: $config.userName, prompt: Text(globalName.isEmpty ? "Use global setting" : globalName))
                TextField("Email", text: $config.userEmail, prompt: Text(globalEmail.isEmpty ? "Use global setting" : globalEmail))
            }
            Section("Signing") {
                overridePicker("Sign commits with GPG", selection: $config.gpgSignCommits, inherited: globalSigning)
                overridePicker("Sign tags with GPG", selection: $config.gpgSignTags, inherited: globalTagSigning)
                TextField("Signing Key", text: $config.signingKey, prompt: Text("Use global setting"))
            }
            Section("Network") {
                TextField("HTTP Proxy", text: $config.httpProxy, prompt: Text("http://127.0.0.1:9090"))
                overridePicker("Prune remote branches on fetch", selection: $config.pruneOnFetch, inherited: globalPrune)
            }
        }
        .formStyle(.grouped)
    }

    private var fetch: some View {
        Form {
            Section {
                Toggle("Skip the Fetch sheet", isOn: $skipsFetchSheet)
                if skipsFetchSheet {
                    Picker("Fetch From", selection: $fetchOptions.remote) {
                        Text("All Remotes").tag(String?.none)
                        Divider()
                        ForEach(model.remotes) { Text($0.name).tag(String?.some($0.name)) }
                    }
                    Toggle("Prune deleted remote branches", isOn: $fetchOptions.prune)
                    Toggle("Don’t fetch tags", isOn: $fetchOptions.noTags)
                }
            } footer: {
                Text("Fetch uses these options right away instead of asking.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func overridePicker(_ title: String, selection: Binding<Bool?>, inherited: Bool) -> some View {
        Picker(title, selection: selection) {
            Text("Use Global Setting (\(inherited ? "On" : "Off"))").tag(Bool?.none)
            Divider()
            Text("On").tag(Bool?.some(true))
            Text("Off").tag(Bool?.some(false))
        }
    }

    private var templatesEditor: some View {
        HStack(alignment: .top, spacing: Space.md) {
            VStack(spacing: 0) {
                List(templates, selection: $selectedTemplate) { template in
                    Text(template.name).tag(template.id)
                }
                .listStyle(.bordered)
                HStack(spacing: Space.xs) {
                    Button("Add Template", systemImage: "plus") {
                        let template = CommitTemplate(name: "New Template", content: "${branch_name}: ")
                        templates.append(template)
                        selectedTemplate = template.id
                    }
                    Button("Remove Template", systemImage: "minus") {
                        templates.removeAll { $0.id == selectedTemplate }
                        selectedTemplate = templates.first?.id
                    }
                    .disabled(selectedTemplate == nil)
                    Spacer()
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .padding(.top, Space.xs)
            }
            .frame(width: Layout.sidebarMin)

            if let index = templates.firstIndex(where: { $0.id == selectedTemplate }) {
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
    }

    private func load() async {
        guard let url = model.url else { return }
        original = await RepositoryConfig.load(in: url)
        config = original
        globalName = await GitConfig.get("user.name", globalFile: AppSettings.shared.globalGitConfig)
        globalEmail = await GitConfig.get("user.email", globalFile: AppSettings.shared.globalGitConfig)
        let globalFile = AppSettings.shared.globalGitConfig
        globalSigning = await GitConfig.inheritedBool("commit.gpgsign", in: url, globalFile: globalFile)
        globalTagSigning = await GitConfig.inheritedBool("tag.gpgsign", in: url, globalFile: globalFile)
        globalPrune = await GitConfig.inheritedBool("fetch.prune", in: url, globalFile: globalFile)
        skipsFetchSheet = model.savedFetch != nil
        fetchOptions = model.savedFetch ?? FetchOptions(remote: model.remotes.isEmpty ? nil : model.defaultRemoteName)
        rules = model.issueTrackerRules
        templates = model.uiState.commitTemplates
        selectedTemplate = templates.first?.id
        loaded = true
    }

    private func save() async {
        guard let url = model.url else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            try await config.save(in: url, old: original)
            let before = model.issueTrackerRules.filter { !$0.isShared }
            let after = rules.filter { !$0.isShared }
            for rule in before where !after.contains(rule) {
                try await IssueTracker.remove(name: rule.name, in: url)
            }
            for rule in after where !before.contains(rule) {
                try await IssueTracker.add(rule, in: url)
            }
            model.uiState.commitTemplates = templates
            model.persistUIState()
            model.saveFetchOptions(skipsFetchSheet ? fetchOptions : nil)
            await model.reload()
            onDismiss()
        } catch {
            errorMessage = "\(error)"
        }
    }
}

/// Issue tracker rules: local ones are editable; rules from a committed `.issuetracker` file are shown read-only.
private struct IssueTrackerEditor: View {
    @Binding var rules: [IssueTrackerRule]
    @State private var name = ""
    @State private var regex = ""
    @State private var urlTemplate = ""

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
                            Button("Remove", systemImage: "trash") { rules.removeAll { $0 == rule } }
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
                        rules.append(IssueTrackerRule(name: name.trimmingCharacters(in: .whitespaces), regexString: regex, urlTemplate: urlTemplate))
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
    }
}
