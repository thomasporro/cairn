import GitCore
import SwiftUI

/// Every setting the search in the Settings window can find. `title` is also the label on the page,
/// so a result always reads like the row it leads to.
enum SettingsItem: Hashable, CaseIterable {
    case theme, accentColor, appIcon, editorFont, editorFontSize, collapsedFolders, compactBranchNames, avatars
    case userName, email, hostingAccounts, backgroundFetch, fetchInterval, recoverLostWork, recoveryDays, cloneFolder
    case mergeTool, mergeCommand, terminal, editor, commandLineTool
    case repositoryAccount, repositoryUserName, repositoryEmail, signCommits, signTags, signingKey
    case skipFetchSheet, httpProxy, pruneOnFetch, issueTrackers, commitTemplates
    case automaticUpdates, nightlyBuilds, reportBug
    case shortcut(Shortcut)

    static let allCases: [SettingsItem] = [
        .theme, .accentColor, .appIcon, .editorFont, .editorFontSize, .collapsedFolders, .compactBranchNames, .avatars,
        .userName, .email, .hostingAccounts, .backgroundFetch, .fetchInterval, .recoverLostWork, .recoveryDays, .cloneFolder,
        .mergeTool, .mergeCommand, .terminal, .editor, .commandLineTool,
        .repositoryAccount, .repositoryUserName, .repositoryEmail, .signCommits, .signTags, .signingKey,
        .skipFetchSheet, .httpProxy, .pruneOnFetch, .issueTrackers, .commitTemplates,
        .automaticUpdates, .nightlyBuilds, .reportBug,
    ] + Shortcut.allCases.map(SettingsItem.shortcut)

    var title: String { info.title }
    var page: SettingsTab { info.page }
    var section: String { info.section }

    /// `keywords` are words people may type that are not on the page.
    private var info: (page: SettingsTab, section: String, title: String, keywords: String) {
        switch self {
        case .theme: (.appearance, "Theme", "Theme", "dark mode light system")
        case .accentColor: (.appearance, "Theme", "Accent Color", "colour tint highlight")
        case .appIcon: (.appearance, "App Icon", "App Icon", "dock colour color badge glass")
        case .editorFont: (.appearance, "Editor Font", "Editor Font", "monospace typeface code diff")
        case .editorFontSize: (.appearance, "Editor Font", "Editor Font Size", "text zoom code diff")
        case .collapsedFolders: (.appearance, "Sidebar", "Keep checked-out branch visible when collapsing folders", "current")
        case .compactBranchNames: (.appearance, "Commit Graph", "Use compact branch names in commit graph", "history badge remote")
        case .avatars: (.appearance, "Authors", "Show pictures of authors", "avatar gravatar libravatar photo privacy email")
        case .userName: (.git, "Identity", "User Name", "author user.name global")
        case .email: (.git, "Identity", "Email", "author user.email global mail")
        case .hostingAccounts: (.git, "Git Hosting Accounts", "Git Hosting Accounts",
                                "token password keychain login avatar github gitlab azure devops bitbucket codeberg gitea gitee")
        case .backgroundFetch: (.git, "Fetch", "Background Fetch", "automatic auto-fetch check new commits")
        case .fetchInterval: (.git, "Fetch", "Fetch Interval", "automatic auto-fetch background interval minutes")
        case .recoverLostWork: (.git, "Recover Lost Work", "Save a copy before discarding work",
                                "backup undo snapshot time machine restore lost recover discard reset")
        case .recoveryDays: (.git, "Recover Lost Work", "Keep Copies For", "retention days backup snapshot delete space")
        case .cloneFolder: (.git, "Clone", "Default Clone Folder", "directory location")
        case .mergeTool: (.tools, "External Merge Tool", "Merge Tool", "preset filemerge opendiff kaleidoscope vs code conflict")
        case .mergeCommand: (.tools, "External Merge Tool", "Merge Command", "guitool conflict")
        case .terminal: (.tools, "Open In", "Terminal", "shell iterm console")
        case .editor: (.tools, "Open In", "Editor", "vs code xcode zed sublime")
        case .commandLineTool: (.tools, "Command Line Tool", "Command Line Tool", "cli cairn install uninstall symlink path")
        case .repositoryAccount: (.repositories, "Account", "Account", "sign in login token password credentials keychain hosting")
        case .repositoryUserName: (.repositories, "Identity", "User Name", "author user.name local")
        case .repositoryEmail: (.repositories, "Identity", "Email", "author user.email local mail")
        case .signCommits: (.repositories, "Signing", "Sign commits with GPG", "signature gpgsign")
        case .signTags: (.repositories, "Signing", "Sign tags with GPG", "signature gpgsign")
        case .signingKey: (.repositories, "Signing", "Signing Key", "gpg signature")
        case .skipFetchSheet: (.repositories, "Fetch", "Skip the Fetch sheet", "options remote tags prune")
        case .httpProxy: (.repositories, "Network", "HTTP Proxy", "https")
        case .pruneOnFetch: (.repositories, "Network", "Prune remote branches on fetch", "delete")
        case .issueTrackers: (.repositories, "Issue Trackers", "Issue Trackers", "rules links jira github regex")
        case .commitTemplates: (.repositories, "Commit Templates", "Commit Templates", "message")
        case .automaticUpdates: (.about, "Updates", "Check for updates automatically", "version release sparkle download install")
        case .nightlyBuilds: (.about, "Updates", "Get nightly builds", "beta develop preview test early channel")
        case .reportBug: (.reportBug, "Report a Bug", "Report a Bug", "issue github problem crash feedback support")
        case .shortcut(let shortcut): (.keyboardShortcuts, shortcut.group.title, shortcut.title,
                                       "shortcut key hotkey \(shortcut.keys) \(shortcut.spokenKeys)")
        }
    }

    /// Every word typed must be somewhere in the title, page, section or keywords.
    func matches(_ query: String) -> Bool {
        let text = "\(title) \(page.title) \(section) \(info.keywords)"
        return query.split(whereSeparator: \.isWhitespace).allSatisfy { PaletteFilter.matches(String($0), text) }
    }
}

/// A row of the Settings sidebar: a page, or a search result.
enum SettingsRow: Hashable {
    case page(SettingsTab)
    case setting(SettingsItem)
    case repository(path: String)
}

/// The search in the Settings sidebar, and the setting it points at.
@MainActor @Observable
final class SettingsSearch {
    struct Highlight {
        let item: SettingsItem
        /// New each time, so the same setting can be pointed at twice.
        let id = UUID()
    }

    var query = ""
    /// The search on the Keyboard Shortcuts page.
    var shortcutQuery = ""
    fileprivate(set) var selected: SettingsRow?
    /// The repository whose settings are in the results.
    fileprivate(set) var repository: RepositorySettingsModel?
    fileprivate(set) var highlight: Highlight?

    var isActive: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    func clear() {
        query = ""
        selected = nil
        highlight = nil
    }

    fileprivate func point(at item: SettingsItem) {
        shortcutQuery = ""
        let new = Highlight(item: item)
        highlight = new
        Task {
            try? await Task.sleep(for: .seconds(2))
            if highlight?.id == new.id { highlight = nil }
        }
    }
}

extension LauncherModel {
    /// Results show settings of the repository on screen, else of the active tab.
    func beginSettingsSearch() {
        settingsSearch.selected = nil
        if case .repository(let shown) = settingsPath.first {
            settingsSearch.repository = shown
        } else {
            settingsSearch.repository = active.url.map { RepositorySettingsModel(url: $0, launcher: self) }
        }
    }

    func selectSettingsRow(_ row: SettingsRow) {
        settingsSearch.selected = row
        settingsSearch.highlight = nil
        switch row {
        case .page(let tab):
            showSettings(tab)
        case .repository(let path):
            let model = RepositorySettingsModel(url: URL(fileURLWithPath: path), launcher: self)
            settingsSearch.repository = model
            showSettings(.repositories, path: [.repository(model)])
        case .setting(let item):
            if item.page == .repositories {
                // No repository open: the list is where you pick one.
                guard let model = settingsSearch.repository else { return showSettings(.repositories) }
                showSettings(.repositories, path: [.repository(model)])
            } else {
                showSettings(item.page)
            }
            settingsSearch.point(at: item)
        }
    }
}

/// A grouped form that scrolls to the setting the search points at.
struct SettingsForm<Content: View>: View {
    /// False while rows can still appear and move the others.
    var isReady = true
    @ViewBuilder let content: Content
    @Environment(SettingsSearch.self) private var search

    var body: some View {
        ScrollViewReader { proxy in
            Form { content }
                .formStyle(.grouped)
                .task(id: isReady ? search.highlight?.id : nil) {
                    guard isReady, let item = search.highlight?.item else { return }
                    // The page may have been made just now: let it lay out first.
                    try? await Task.sleep(for: .milliseconds(50))
                    if !Task.isCancelled { proxy.scrollTo(item, anchor: .center) }
                }
        }
    }
}

extension View {
    /// Marks the row of a setting, so the search can scroll to it and highlight it.
    func settingsItem(_ item: SettingsItem) -> some View { modifier(SettingsItemRow(item: item)) }
}

private struct SettingsItemRow: ViewModifier {
    let item: SettingsItem
    @Environment(SettingsSearch.self) private var search

    func body(content: Content) -> some View {
        let isOn = search.highlight?.item == item
        content
            .background {
                // Grouped forms on macOS ignore `listRowBackground`. With the corners of the card around
                // the rows, the border reaches every edge and stays inside it on the first and last row.
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .strokeBorder(Palette.accent, lineWidth: 2)
                    .padding(-Layout.settingsRowInset)
                    .opacity(isOn ? 1 : 0)
                    .animation(isOn ? nil : SidebarMotion.highlightFade, value: isOn)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .id(item)
    }
}
