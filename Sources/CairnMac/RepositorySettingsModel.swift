import Foundation
import GitCore
import Observation

/// One repository's settings (C# `RepositoryConfigure`), for any repository in Settings > Repositories.
/// Changes apply right away. An open tab keeps its own copy of some of them, so those go through the tab.
@MainActor @Observable
final class RepositorySettingsModel {
    let url: URL
    let name: String
    private unowned let launcher: LauncherModel

    var config = RepositoryConfig()
    private var saved = RepositoryConfig()
    private(set) var inherited = RepositoryConfig()
    private(set) var rules: [IssueTrackerRule] = []
    private(set) var remotes: [Remote] = []
    private(set) var accountChoices: [String: AccountChoice] = [:]
    private var storedState = RepoUIState()
    private(set) var isLoaded = false
    var errorMessage: String?
    @ObservationIgnored private var lastWrite: Task<Void, Never>?

    init(url: URL, name: String? = nil, launcher: LauncherModel) {
        self.url = url
        self.name = name ?? url.lastPathComponent
        self.launcher = launcher
    }

    private var tab: RepoModel? { launcher.pages.first { $0.url?.path == url.path } }
    var isOpen: Bool { tab != nil }
    private var uiState: RepoUIState { tab?.uiState ?? storedState }

    func load() async {
        await lastWrite?.value
        storedState = RepoModel.loadUIState(from: launcher.active.uiStateStore, path: url.path)
        let globalFile = AppSettings.shared.globalGitConfig
        var inherited = RepositoryConfig()
        inherited.gpgSignCommits = await GitConfig.inheritedBool("commit.gpgsign", in: url, globalFile: globalFile)
        inherited.gpgSignTags = await GitConfig.inheritedBool("tag.gpgsign", in: url, globalFile: globalFile)
        inherited.pruneOnFetch = await GitConfig.inheritedBool("fetch.prune", in: url, globalFile: globalFile)
        self.inherited = inherited
        await loadInheritedIdentity()
        let loaded = Remotes.parse((try? await Git.run(Remotes.args, in: url)) ?? "")
        await SSHAlias.learn(loaded.flatMap { [$0.url, $0.pushURL].compactMap(\.self) })
        remotes = loaded
        await loadAccountChoices()
        rules = await IssueTracker.loadRules(in: url)
        // Someone may already be typing when the page comes back.
        if config == saved { config = await RepositoryConfig.load(in: url); saved = config }
        isLoaded = true
    }

    /// Who commits when the repository's own fields are empty: its account, else git's global settings.
    private func loadInheritedIdentity() async {
        let globalFile = AppSettings.shared.globalGitConfig
        let identity = await CommitIdentity.load(in: url, extraEnv: globalFile.map { ["GIT_CONFIG_GLOBAL": $0.path] } ?? [:])
        func value(_ part: CommitIdentity.Part, _ key: String) async -> String {
            part.source == .repository ? await GitConfig.get(key, globalFile: globalFile) : part.value
        }
        inherited.userName = await value(identity.name, "user.name")
        inherited.userEmail = await value(identity.email, "user.email")
    }

    // MARK: - Kept in .git/config

    func saveConfig() {
        guard isLoaded, config != saved else { return }
        write { [self] in
            let new = config
            do {
                try await new.save(in: url, old: saved)
                saved = new
            } catch {
                // Show what git has, not what it refused.
                saved = await RepositoryConfig.load(in: url)
                config = saved
                throw error
            }
        }
    }

    func addRule(_ rule: IssueTrackerRule) {
        write { [self] in try await IssueTracker.add(rule, in: url) }
    }

    func removeRule(_ rule: IssueTrackerRule) {
        write { [self] in try await IssueTracker.remove(name: rule.name, in: url) }
    }

    // MARK: - Accounts

    /// The hosts of the remotes, each with the web address of one repository on it. SSH remotes count too:
    /// their account loads avatars.
    var accountHosts: [(host: String, address: String)] {
        var seen = Set<String>()
        return remotes.flatMap { [$0.url, $0.pushURL].compactMap(\.self) }.compactMap { url in
            guard let address = GitHostingService.visitURL(for: url)?.absoluteString,
                  let host = HostingAccount.httpsHost(of: address), seen.insert(host).inserted else { return nil }
            return (host, address)
        }
    }

    private func loadAccountChoices() async {
        var choices: [String: AccountChoice] = [:]
        for (host, _) in accountHosts { choices[host] = await AccountChoice.load(host: host, in: url) }
        accountChoices = choices
    }

    func setAccount(_ choice: AccountChoice?, host: String) {
        accountChoices[host] = choice
        write { [self] in
            defer { Task { await loadAccountChoices() } }
            try await AccountChoice.save(choice, host: host, in: url)
            await loadInheritedIdentity()
            await tab?.loadCommitIdentity()
            tab?.pullRequestAccountChanged()
            await AvatarStore.shared.invalidateCredentialsAndMissingCache()
        }
    }

    /// One write at a time: git refuses a second one while the config file is locked.
    private func write(_ change: @escaping @MainActor () async throws -> Void) {
        let previous = lastWrite
        lastWrite = Task {
            await previous?.value
            do {
                try await change()
                errorMessage = nil
            } catch {
                errorMessage = "\(error)"
            }
            rules = await IssueTracker.loadRules(in: url)
            await tab?.reload()
        }
    }

    // MARK: - Kept by Cairn

    /// nil when Fetch opens its sheet, also when the saved remote is gone.
    var savedFetch: FetchOptions? {
        guard let options = uiState.savedFetch else { return nil }
        if let remote = options.remote, !remotes.contains(where: { $0.name == remote }) { return nil }
        return options
    }

    func setSavedFetch(_ options: FetchOptions?) {
        changeUIState { $0.savedFetch = options }
    }

    /// What the options start from when the sheet is first skipped.
    var defaultFetch: FetchOptions {
        FetchOptions(remote: tab?.defaultRemoteName ?? (remotes.first { $0.name == "origin" } ?? remotes.first)?.name)
    }

    var templates: [CommitTemplate] { uiState.commitTemplates }

    func setTemplates(_ templates: [CommitTemplate]) {
        guard templates != self.templates else { return }
        changeUIState { $0.commitTemplates = templates }
    }

    private func changeUIState(_ change: (inout RepoUIState) -> Void) {
        if let tab {
            change(&tab.uiState)
            tab.persistUIState()
            MenuCommandBridge.shared.refresh() // The menu says "Fetch" or "Fetch…".
        } else {
            storedState = RepoModel.changeUIState(in: launcher.active.uiStateStore, path: url.path, change)
        }
    }
}

/// Pages inside Settings > Repositories.
enum SettingsRoute: Hashable {
    case repository(RepositorySettingsModel)
    case issueTrackers(RepositorySettingsModel)
    case templates(RepositorySettingsModel)
}

extension RepositorySettingsModel: Hashable {
    nonisolated static func == (lhs: RepositorySettingsModel, rhs: RepositorySettingsModel) -> Bool { lhs === rhs }
    nonisolated func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}
