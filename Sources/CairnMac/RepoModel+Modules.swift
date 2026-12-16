import Foundation
import GitCore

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
            showFailure("Couldn’t Update Submodules", error)
        }
    }
}

extension RepoModel {
    /// Lock, unlock and prune: one git call, then reload.
    func runWorktreeCommand(_ args: [String]) async {
        guard let url else { return }
        do {
            _ = try await Git.run(args, in: url)
            await reload()
        } catch {
            showFailure("Worktree Command Failed", error)
        }
    }
}
