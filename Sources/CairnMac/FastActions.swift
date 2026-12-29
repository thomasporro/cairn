import GitCore
import SwiftUI

/// Keys that act on the selected row of the list with the focus.
extension Shortcut {
    /// A tooltip with the keys at its end: "Drop stash (⌫)".
    func help(_ text: String) -> String { "\(text) (\(keys))" }

    func matches(_ press: KeyPress) -> Bool {
        // The ⌫ key sends U+007F; `KeyEquivalent.delete` is U+0008.
        let pressed: KeyEquivalent = press.key.character == "\u{7F}" ? .delete : press.key
        return pressed.character.lowercased() == key.character.lowercased()
            && press.modifiers.intersection([.command, .shift, .option, .control]) == modifiers
    }
}

extension View {
    /// Runs `action` once per press, not while the key is held. It returns false when the selection has nothing to act on.
    func onShortcut(_ shortcut: Shortcut, perform action: @escaping () -> Bool) -> some View {
        onKeyPress(phases: .down) { press in
            shortcut.matches(press) && action() ? .handled : .ignored
        }
    }

    /// Edit > Copy (⌘C) for a list; nil when there is nothing to copy.
    func copiesText(_ text: @escaping () -> String?) -> some View {
        onCopyCommand { text().map { [NSItemProvider(object: $0 as NSString)] } ?? [] }
    }

    /// Open File, Copy and Copy Full Path for a list of files. `paths` are the selected ones, relative to the repository.
    func fileShortcuts(_ model: RepoModel, paths: @escaping () -> [String]) -> some View {
        onShortcut(.openFile) {
            let paths = paths()
            guard paths.count == 1, model.fileExistsOnDisk(paths[0]) else { return false }
            model.openFile(paths[0])
            return true
        }
        .onShortcut(.copyFullPath) {
            let full = paths().compactMap { model.fileURL(for: $0)?.path }
            guard !full.isEmpty else { return false }
            model.copyToPasteboard(full.joined(separator: "\n"))
            return true
        }
        .copiesText {
            let paths = paths()
            return paths.isEmpty ? nil : paths.joined(separator: "\n")
        }
    }
}

extension RepoModel {
    /// The branch selected in the sidebar, unless the filter hides it: no command may touch what is not shown.
    var selectedSidebarBranch: Branch? {
        guard case .branch(let id) = sidebarSelection, let branch = branches.first(where: { $0.id == id }) else { return nil }
        return isShownInSidebar(branch.name, section: branch.isLocal ? "local" : "remote") ? branch : nil
    }

    var selectedSidebarTag: Tag? {
        guard case .tag(let name) = sidebarSelection, isShownInSidebar(name, section: "tags") else { return nil }
        return tags.first { $0.name == name }
    }

    var selectedSidebarRemote: Remote? {
        guard case .remote(let name) = sidebarSelection, let remote = remotes.first(where: { $0.name == name }) else { return nil }
        // The filter shows a remote only for its branches, not for its own name.
        guard !sidebarFilter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return isShownInSidebar(name, section: "remote") ? remote : nil
        }
        let branches = branches.filter { $0.remoteAndBranch?.remote == name }
        return branches.contains { isShownInSidebar($0.name, section: "remote") } ? remote : nil
    }

    var selectedSidebarPullRequest: PullRequest? {
        guard case .pullRequest(let number) = sidebarSelection, pullRequestContext != nil,
              !sidebarFilter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !collapsedSections.contains("pullRequests") else { return nil }
        return SearchFilters.filterPullRequests(shownPullRequests, query: sidebarFilter).first { $0.number == number }
    }

    /// The filter opens every section.
    private func isShownInSidebar(_ name: String, section: String) -> Bool {
        let query = sidebarFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty ? !collapsedSections.contains(section) : name.localizedCaseInsensitiveContains(query)
    }

    /// The commit selected in History when it is the only one.
    var singleSelectedCommit: Commit? {
        guard selectedBatch == nil, let selectedCommit else { return nil }
        return historyRows.first { $0.id == selectedCommit }
    }
}
