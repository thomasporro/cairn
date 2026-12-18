import Foundation
import GitCore

/// Welcome page groups (C# `CreateGroup`, `MoveRepositoryNode`, `ScanRepositories`, `EditRepositoryNode`).
extension RepoModel {
    var welcomeTree: [WelcomeNode] { welcomeTree(heads: welcomeHeads) }

    /// Branch and worktree parent of each listed repository, read from its `.git`.
    /// shortcut: reads two small files per repository on each call; cache it if lists reach hundreds.
    var welcomeHeads: [String: RepositoryHead] {
        Dictionary(recentRepositories.compactMap { entry in RepositoryHead.read(entry.path).map { (entry.path, $0) } },
                   uniquingKeysWith: { first, _ in first })
    }

    /// The tree without worktrees whose main repository is listed: those show under it (`welcomeWorktrees`).
    func welcomeTree(heads: [String: RepositoryHead]) -> [WelcomeNode] {
        let listed = Set(recentRepositories.map(\.path))
        let shown = recentRepositories.filter { heads[$0.path]?.worktreeOf.map { !listed.contains($0) } ?? true }
        return RepositoryGroups.tree(entries: shown, groups: recentGroups)
    }

    /// Listed worktrees by the path of their listed main repository, sorted by branch.
    func welcomeWorktrees(heads: [String: RepositoryHead]) -> [String: [RepositoryEntry]] {
        let listed = Set(recentRepositories.map(\.path))
        let nested = recentRepositories.filter { heads[$0.path]?.worktreeOf.map(listed.contains) ?? false }
        return Dictionary(grouping: nested) { heads[$0.path]!.worktreeOf! }
            .mapValues { $0.sorted { heads[$0.path]!.branch.localizedStandardCompare(heads[$1.path]!.branch) == .orderedAscending } }
    }

    /// Every group path, including parents implied by entries, for "Move to Group" menus.
    var allWelcomeGroups: [String] {
        func collect(_ nodes: [WelcomeNode]) -> [String] {
            nodes.flatMap { node -> [String] in
                if case .group(let path, let children) = node { return [path] + collect(children) }
                return []
            }
        }
        return collect(welcomeTree)
    }

    func moveRecentRepository(path: String, toGroup group: String?) {
        refreshWelcome()
        var entries = recentRepositories
        RepositoryGroups.move(path, toGroup: group, in: &entries)
        saveWelcome(entries: entries, groups: recentGroups)
    }

    func renameRecentRepository(path: String, to name: String) {
        refreshWelcome()
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, let i = recentRepositories.firstIndex(where: { $0.path == path }) else { return }
        var entries = recentRepositories
        entries[i].name = name
        saveWelcome(entries: entries, groups: recentGroups)
    }

    func createGroup(named name: String, in parent: String?) {
        refreshWelcome()
        guard let path = groupPath(name, in: parent) else { return }
        saveWelcome(entries: recentRepositories, groups: recentGroups + [path])
    }

    func renameGroup(_ path: String, to name: String) {
        refreshWelcome()
        guard let newPath = groupPath(name, in: RepositoryGroups.parentPath(of: path)), newPath != path else { return }
        var entries = recentRepositories
        var groups = allWelcomeGroups // implied groups must be stored to survive the rename
        RepositoryGroups.renameGroup(path, to: newPath, entries: &entries, groups: &groups)
        saveWelcome(entries: entries, groups: groups)
    }

    func deleteGroup(_ path: String) {
        refreshWelcome()
        var entries = recentRepositories
        var groups = recentGroups
        RepositoryGroups.deleteGroup(path, entries: &entries, groups: &groups)
        saveWelcome(entries: entries, groups: groups)
    }

    /// Adds every repository under `folder` to a group named after it; known ones keep their place.
    func scanForRepositories(in folder: URL) async {
        let found = await Task.detached { RepositoryScanner.scan(folder) }.value
        guard !found.isEmpty else { return }
        let group = folder.lastPathComponent
        refreshWelcome()
        var entries = recentRepositories
        for url in found where !entries.contains(where: { $0.path == url.path }) {
            var entry = RepositoryEntry(path: url.path)
            entry.group = group
            entries.append(entry)
        }
        saveWelcome(entries: entries, groups: recentGroups + [group])
    }

    private func groupPath(_ name: String, in parent: String?) -> String? {
        let name = name.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "/", with: "-")
        guard !name.isEmpty else { return nil }
        return parent.map { "\($0)/\(name)" } ?? name
    }

    /// Every tab has its own copy of the list; edits start from the file so they keep what other tabs added.
    private func refreshWelcome() {
        recentRepositories = recentStore.load()
        recentGroups = recentStore.loadGroups()
    }

    private func saveWelcome(entries: [RepositoryEntry], groups: [String]) {
        let groups = Array(Set(groups))
        try? recentStore.save(entries)
        try? recentStore.saveGroups(groups)
        recentRepositories = entries
        recentGroups = groups.sorted()
    }
}
