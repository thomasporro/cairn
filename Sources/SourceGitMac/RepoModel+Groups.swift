import Foundation
import GitCore

/// Welcome page groups (C# `CreateGroup`, `MoveRepositoryNode`, `ScanRepositories`, `EditRepositoryNode`).
extension RepoModel {
    var welcomeTree: [WelcomeNode] {
        RepositoryGroups.tree(entries: recentRepositories, groups: recentGroups)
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
        var entries = recentRepositories
        RepositoryGroups.move(path, toGroup: group, in: &entries)
        saveWelcome(entries: entries, groups: recentGroups)
    }

    func renameRecentRepository(path: String, to name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, let i = recentRepositories.firstIndex(where: { $0.path == path }) else { return }
        var entries = recentRepositories
        entries[i].name = name
        saveWelcome(entries: entries, groups: recentGroups)
    }

    func createGroup(named name: String, in parent: String?) {
        guard let path = groupPath(name, in: parent) else { return }
        saveWelcome(entries: recentRepositories, groups: recentGroups + [path])
    }

    func renameGroup(_ path: String, to name: String) {
        guard let newPath = groupPath(name, in: RepositoryGroups.parentPath(of: path)), newPath != path else { return }
        var entries = recentRepositories
        var groups = allWelcomeGroups // implied groups must be stored to survive the rename
        RepositoryGroups.renameGroup(path, to: newPath, entries: &entries, groups: &groups)
        saveWelcome(entries: entries, groups: groups)
    }

    func deleteGroup(_ path: String) {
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

    private func saveWelcome(entries: [RepositoryEntry], groups: [String]) {
        let groups = Array(Set(groups))
        try? recentStore.save(entries)
        try? recentStore.saveGroups(groups)
        recentRepositories = entries
        recentGroups = groups.sorted()
    }
}

/// Submodule actions (C# `SubmoduleCollection`, `UpdateSubmodules`).
extension RepoModel {
    /// Opens an initialized submodule as its own repository tab.
    func openSubmodule(_ submodule: Submodule) {
        guard let url, submodule.isInitialized else { return }
        let target = url.appendingPathComponent(submodule.path)
        if let openInTab { openInTab(target) } else { openRepository(target) }
    }

    func updateSubmodules(_ paths: [String], remote: Bool = false) async {
        guard let url else { return }
        do {
            try await withWatcherSuspended { try await Submodules.update(paths: paths, remote: remote, in: url) }
            await reload()
        } catch {
            self.error = "\(error)"
        }
    }
}
