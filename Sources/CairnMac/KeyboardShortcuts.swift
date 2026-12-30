import AppKit
import GitCore
import SwiftUI

/// Every keyboard shortcut in Cairn. The menus and views read their keys from here, and
/// Settings > Keyboard Shortcuts lists them, so the two cannot disagree.
enum Shortcut: String, CaseIterable, Identifiable {
    // Fast Actions
    case applyStash, popStash, dropStash
    case checkoutBranch, renameBranch, deleteSidebarItem
    case stageOrUnstage, discardSelected
    case newBranchFromCommit, newTagOnCommit
    case openFile, copySelected, copyFullPath
    // Dialogs
    case confirmSheet, confirmDeletion, cancelSheet
    // File
    case newTab, openRepository, cloneRepository, closeTab
    // Edit
    case find, findNext, findPrevious, findInDiff
    // View
    case actualSize, zoomIn, zoomOut
    case commandPalette, repositoryCommands, switchTab
    case history, localChanges, stashes, statistics
    case commitInfo, commitChanges, commitFiles
    case nextHunk, previousHunk, moreDiffLines, fewerDiffLines, nextChangedFile, previousChangedFile
    case searchCommits, filterSidebar, goToParentCommit, goToChildCommit
    // Window
    case previousTab, nextTab, configureWorkspaces
    // Repository
    case fetch, pull, push, commitWithAutoStage, commitAndPush, newBranch, stashChanges
    case recoverLostWork, showInFinder, openInTerminal, reload
    // Local Changes
    case stageAll, unstageAll, discard, quickLook, switchFileList
    // Commit Message
    case commit
    // Pull Request
    case sendComment, markViewed, reviewPullRequest, commentOnLine
    // Conflict Editor
    case previousConflict, nextConflict, useMine, useTheirs, undoConflict

    enum Group: String, CaseIterable, Identifiable {
        case file = "File", edit = "Edit", view = "View", window = "Window", repository = "Repository"
        case localChanges = "Local Changes", commitMessage = "Commit Message", conflictEditor = "Conflict Editor"
        case dialogs = "Dialogs", pullRequest = "Pull Request"
        case sidebarActions = "Fast Actions: Sidebar", localChangesActions = "Fast Actions: Local Changes"
        case historyActions = "Fast Actions: History", stashesActions = "Fast Actions: Stashes"
        case everyPageActions = "Fast Actions: Every Page"

        var id: String { rawValue }
        var title: String { rawValue }
        /// Keys for the selected row. Each page has its own list, so pages can share a key.
        var isFastActions: Bool {
            [.sidebarActions, .localChangesActions, .historyActions, .stashesActions, .everyPageActions].contains(self)
        }
        /// Menu bar groups share one key space; the others only work in their own view.
        var isMenu: Bool { [.file, .edit, .view, .window, .repository].contains(self) }
    }

    var id: String { rawValue }
    var title: String { info.title }
    var group: Group { info.group }
    var key: KeyEquivalent { resolved.key }
    var modifiers: EventModifiers { resolved.modifiers }
    var keyboardShortcut: KeyboardShortcut {
        KeyboardShortcut(key, modifiers: modifiers, localization: Self.layoutKeys.contains(info.key.character) ? .custom : .automatic)
    }

    /// Keys that move between layouts follow the one in use, so menus and this page show what to press.
    private static let layoutKeys: Set<Character> = ["=", "`"]
    private var resolved: (key: KeyEquivalent, modifiers: EventModifiers) {
        guard Self.layoutKeys.contains(info.key.character) else { return (info.key, info.modifiers) }
        let (character, extra) = KeyLayout.resolve(info.key.character)
        return (KeyEquivalent(character), info.modifiers.union(extra))
    }

    /// Command names as their menu or button shows them, without the part that changes.
    private var info: (group: Group, title: String, key: KeyEquivalent, modifiers: EventModifiers) {
        switch self {
        case .applyStash: (.stashesActions, "Apply Stash…", .return, [])
        case .popStash: (.stashesActions, "Pop Stash", .return, .shift)
        case .dropStash: (.stashesActions, "Drop Stash…", .delete, [])
        case .checkoutBranch: (.sidebarActions, "Checkout Branch or Open Pull Request", .return, [])
        case .renameBranch: (.sidebarActions, "Rename Branch…", KeyEquivalent(Character(UnicodeScalar(NSF2FunctionKey)!)), [])
        case .deleteSidebarItem: (.sidebarActions, "Delete Branch, Tag or Remote…", .delete, [])
        case .stageOrUnstage: (.localChangesActions, "Stage or Unstage File", .return, [])
        case .discardSelected: (.localChangesActions, "Discard Changes…", .delete, [])
        case .newBranchFromCommit: (.historyActions, "New Branch from Commit…", "b", [.command, .shift])
        case .newTagOnCommit: (.historyActions, "New Tag on Commit…", "t", [.command, .shift])
        case .openFile: (.everyPageActions, "Open File", "o", .command)
        case .copySelected: (.everyPageActions, "Copy Name, Message, Path, SHA or URL", "c", .command)
        case .copyFullPath: (.everyPageActions, "Copy Full Path", "c", [.command, .option])
        case .newTab: (.file, "New Tab…", "t", .command)
        case .openRepository: (.file, "Open Repository…", "l", .command)
        case .cloneRepository: (.file, "Clone Repository…", "r", .command)
        case .closeTab: (.file, "Close Tab", "w", .command)
        case .find: (.edit, "Find…", "f", .command)
        case .findNext: (.edit, "Find Next", "g", .command)
        case .findPrevious: (.edit, "Find Previous", "g", [.command, .shift])
        case .findInDiff: (.edit, "Find in Diff…", "f", [.command, .option, .shift])
        case .actualSize: (.view, "Actual Size", "0", .command)
        case .zoomIn: (.view, "Zoom In", "=", .command)
        case .zoomOut: (.view, "Zoom Out", "-", .command)
        case .commandPalette: (.view, "Command Palette…", "k", .command)
        case .repositoryCommands: (.view, "Repository Commands…", "p", [.command, .shift])
        case .switchTab: (.view, "Switch Tab…", "p", .command)
        case .history: (.view, "History", "1", .command)
        case .localChanges: (.view, "Local Changes", "2", .command)
        case .stashes: (.view, "Stashes", "3", .command)
        case .statistics: (.view, "Statistics", "4", .command)
        case .commitInfo: (.view, "Commit Info or Pull Request Conversation", "1", [.command, .option])
        case .commitChanges: (.view, "Commit Changes or Pull Request Commits", "2", [.command, .option])
        case .commitFiles: (.view, "Commit Files or Pull Request Files", "3", [.command, .option])
        case .nextHunk: (.view, "Next Hunk", .downArrow, [.command, .option])
        case .previousHunk: (.view, "Previous Hunk", .upArrow, [.command, .option])
        case .moreDiffLines: (.view, "Show More Lines in Diff", "=", [.command, .control])
        case .fewerDiffLines: (.view, "Show Fewer Lines in Diff", "-", [.command, .control])
        case .nextChangedFile: (.view, "Next Changed File", .rightArrow, [.command, .control])
        case .previousChangedFile: (.view, "Previous Changed File", .leftArrow, [.command, .control])
        case .searchCommits: (.view, "Search Commits…", "f", [.command, .shift])
        case .filterSidebar: (.view, "Filter Sidebar…", "f", [.command, .option])
        case .goToParentCommit: (.view, "Go to Parent Commit", .downArrow, .option)
        case .goToChildCommit: (.view, "Go to Child Commit", .upArrow, .option)
        case .previousTab: (.window, "Show Previous Tab", .leftArrow, [.command, .option])
        case .nextTab: (.window, "Show Next Tab", .rightArrow, [.command, .option])
        case .configureWorkspaces: (.window, "Configure Workspaces…", "p", [.command, .option])
        case .fetch: (.repository, "Fetch…", .downArrow, .command)
        case .pull: (.repository, "Pull…", .downArrow, [.command, .shift])
        case .push: (.repository, "Push…", .upArrow, [.command, .shift])
        case .commitWithAutoStage: (.repository, "Commit with Auto-Stage", .return, [.command, .shift])
        case .commitAndPush: (.repository, "Commit and Push", .return, [.command, .option])
        case .newBranch: (.repository, "New Branch…", "b", .command)
        case .stashChanges: (.repository, "Stash Changes…", "s", [.command, .shift])
        case .recoverLostWork: (.repository, "Recover Lost Work…", "z", [.command, .option])
        case .showInFinder: (.repository, "Show in Finder", "e", .command)
        case .openInTerminal: (.repository, "Open in Terminal", "`", .control)
        case .reload: (.repository, "Reload", KeyEquivalent(Character(UnicodeScalar(NSF5FunctionKey)!)), [])
        case .confirmSheet: (.dialogs, "Confirm", .return, [])
        case .confirmDeletion: (.dialogs, "Confirm a Red Button (Delete, Discard, Reset)", .return, .command)
        case .cancelSheet: (.dialogs, "Cancel or Close", .escape, [])
        case .stageAll: (.localChanges, "Stage All", "s", [.command, .option])
        case .unstageAll: (.localChanges, "Unstage All", "u", [.command, .shift])
        case .discard: (.localChanges, "Discard…", .delete, .command)
        case .quickLook: (.localChanges, "Quick Look", .space, [])
        case .switchFileList: (.localChanges, "Switch Between Unstaged and Staged", .tab, [])
        case .commit: (.commitMessage, "Commit", .return, .command)
        case .sendComment: (.pullRequest, "Send Comment or Review", .return, .command)
        case .reviewPullRequest: (.pullRequest, "Review Pull Request…", "r", [.command, .shift])
        case .commentOnLine: (.pullRequest, "Comment on Line…", .return, .option)
        case .markViewed: (.pullRequest, "Mark File as Viewed", "v", [])
        case .previousConflict: (.conflictEditor, "Previous Conflict", .upArrow, .command)
        case .nextConflict: (.conflictEditor, "Next Conflict", .downArrow, .command)
        case .useMine: (.conflictEditor, "Use Mine", .leftArrow, [.command, .option])
        case .useTheirs: (.conflictEditor, "Use Theirs", .rightArrow, [.command, .option])
        case .undoConflict: (.conflictEditor, "Undo", "z", .command)
        }
    }

    /// The keys as a menu shows them: ⌃⌥⇧⌘ order, then the key ("⇧⌘↑").
    var keys: String {
        let mods: [(EventModifiers, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return mods.filter { modifiers.contains($0.0) }.map(\.1).joined() + keyName.glyph
    }

    /// The keys in words, for VoiceOver ("Shift Command Up Arrow").
    var spokenKeys: String {
        let mods: [(EventModifiers, String)] = [(.control, "Control"), (.option, "Option"), (.shift, "Shift"), (.command, "Command")]
        return (mods.filter { modifiers.contains($0.0) }.map(\.1) + [keyName.spoken]).joined(separator: " ")
    }

    /// Every word typed must be in the name, the section or the keys, as symbols or in words ("⌘T", "shift return").
    func matches(_ query: String) -> Bool {
        let text = "\(title) \(group.title) \(keys) \(spokenKeys)"
        return query.split(whereSeparator: \.isWhitespace).allSatisfy { PaletteFilter.matches(String($0), text) }
    }

    private var keyName: (glyph: String, spoken: String) {
        switch key {
        case .upArrow: ("↑", "Up Arrow")
        case .downArrow: ("↓", "Down Arrow")
        case .leftArrow: ("←", "Left Arrow")
        case .rightArrow: ("→", "Right Arrow")
        case .return: ("↩", "Return")
        case .delete: ("⌫", "Delete")
        case .escape: ("esc", "Escape")
        case .space: ("Space", "Space")
        case .tab: ("⇥", "Tab")
        case "=": ("=", "Equals")
        case "+": ("+", "Plus")
        case "-": ("-", "Minus")
        case "`": ("`", "Grave Accent")
        default:
            key.character == Character(UnicodeScalar(NSF5FunctionKey)!) ? ("F5", "F5")
                : key.character == Character(UnicodeScalar(NSF2FunctionKey)!) ? ("F2", "F2")
                : (key.character.uppercased(), key.character.uppercased())
        }
    }
}

extension View {
    func keyboardShortcut(_ shortcut: Shortcut) -> some View { keyboardShortcut(shortcut.keyboardShortcut) }

    func fastActionKey(_ shortcut: Shortcut, isShown: Bool) -> some View {
        keyboardShortcut(isShown ? shortcut.keyboardShortcut : nil)
    }

    /// The key of a button at the bottom of a sheet, shown while the mouse rests on it.
    /// A button that deletes takes `.confirmDeletion`: ↩ alone is too easy to press by accident.
    func sheetKey(_ shortcut: Shortcut) -> some View {
        keyboardShortcut(shortcut).help("Press \(shortcut.keys)")
    }
}

/// Settings > Keyboard Shortcuts: every shortcut by menu and by the view it works in, then the keys for the selected row.
/// The search field stays on top while the list scrolls.
struct KeyboardShortcutsSettings: View {
    @Environment(SettingsSearch.self) private var search
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        @Bindable var search = search
        let shown = Shortcut.allCases.filter { $0.matches(search.shortcutQuery) }
        SettingsForm { KeyboardShortcutsList(shown: shown) }
            .overlay {
                if shown.isEmpty { ContentUnavailableView.search(text: search.shortcutQuery).zoomedEmptyState() }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                SidebarSearchField(
                    prompt: "Search by name or key…", text: $search.shortcutQuery, focus: $isSearchFocused, shortcut: nil,
                    help: "Search shortcuts by name, page or key, such as “stash” or “⌘T”", label: "Shortcut search"
                )
                .padding(.horizontal, Space.md)
            }
            .onDisappear { search.shortcutQuery = "" }
    }
}

private struct KeyboardShortcutsList: View {
    let shown: [Shortcut]

    var body: some View {
        let groups = Shortcut.Group.allCases.filter { group in shown.contains { $0.group == group } }
        ForEach(groups) { group in
            Section {
                ForEach(shown.filter { $0.group == group }) { shortcut in
                    LabeledContent(shortcut.title) {
                        Text(shortcut.keys)
                            .fixedSize()
                            .accessibilityLabel(shortcut.spokenKeys)
                    }
                    .settingsItem(.shortcut(shortcut))
                }
            } header: {
                Text(group.title)
                    .zoomedSectionHeader()
            } footer: {
                VStack(alignment: .leading, spacing: Space.xs) {
                    if group == groups.last(where: \.isFastActions) {
                        Text("Fast Actions work on the selected row of the list you clicked last.")
                    }
                    if group == groups.last {
                        Text("Shortcuts follow the menus. They can't be changed yet.")
                    }
                }
                .font(.scaled(.caption))
                .foregroundStyle(.secondary)
            }
        }
    }
}
