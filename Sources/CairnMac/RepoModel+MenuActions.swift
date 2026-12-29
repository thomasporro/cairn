import AppKit
import GitCore
import SwiftUI

/// Context-menu actions that need no sheet of their own (S-094).
extension RepoModel {
    /// The local branch behind `branch.upstream`, when that remote-tracking branch is known.
    func upstreamBranch(of branch: Branch) -> Branch? {
        guard branch.isLocal, !branch.upstream.isEmpty, !branch.isUpstreamGone else { return nil }
        return branches.first { $0.ref == branch.upstream }
    }

    /// A branch checked out here or in a linked worktree can't be moved without a checkout.
    func isCheckedOutAnywhere(_ branch: Branch) -> Bool {
        branch.isCurrent || worktrees.contains { !$0.isDetached && $0.branchName == branch.name }
    }

    /// Moves a local branch that is not checked out to its upstream (C# `ResetWithoutCheckout`, `branch -f`).
    func fastForward(_ branch: Branch) async {
        guard let url, let upstream = upstreamBranch(of: branch) else { return }
        do {
            try await withWatcherSuspended {
                _ = try await Git.run(BranchCommand.createArgs(name: branch.name, basedOn: upstream.name, force: true), in: url)
            }
            await reload()
            showToast(AppToast(kind: .info, title: "Fast-Forwarded", message: "\(branch.name) is now at \(upstream.name)."))
        } catch {
            showFailure("Couldn’t Fast-Forward \(branch.name)", error)
        }
    }

    /// `fetch <remote> <branch>:<local>` (C# `FetchInto`).
    func fetchInto(_ branch: Branch) async {
        guard let url, let pair = branch.upstreamRemoteAndBranch, !isQuickFetching else { return }
        isQuickFetching = true
        defer { isQuickFetching = false }
        do {
            try await withWatcherSuspended {
                try await FetchCommand.fetchInto(remote: pair.remote, remoteBranch: pair.branch, localBranch: branch.name, in: url)
            }
            await reload()
            fetchFinished()
        } catch {
            showFailure("Couldn’t Fetch into \(branch.name)", error)
        }
    }

    /// Pushes `commit` and the commits before it to the current branch's upstream (C# `PushRevision`).
    func pushUpToHere(_ commit: Commit) async {
        guard let url, let current = currentBranch, let pair = current.upstreamRemoteAndBranch else { return }
        let alert = NSAlert()
        alert.messageText = "Push \(commit.shortSHA) to \(pair.remote)/\(pair.branch)?"
        alert.informativeText = "This commit and the commits before it are pushed. Newer commits on \(current.name) stay local."
        alert.addButton(withTitle: "Push")
        alert.addButton(withTitle: "Cancel")
        guard await confirm(alert) else { return }
        do {
            try await PushCommand.pushRevision(sha: commit.sha, remote: pair.remote, remoteBranch: pair.branch, in: url)
            await reload()
            pullRequestsChanged()
            showToast(AppToast(kind: .info, title: "Pushed", message: "\(commit.shortSHA) is on \(pair.remote)/\(pair.branch)."))
        } catch {
            showFailure("Couldn’t Push", error)
        }
    }

    /// Commits on the current branch that its upstream does not have yet: where Push up to Here applies.
    func loadUnpushedCommits() async {
        guard let url, let current = currentBranch, current.ahead > 0, upstreamBranch(of: current) != nil else {
            unpushedCommits = []
            return
        }
        let out = (try? await Git.run(["rev-list", "\(current.upstream)..HEAD"], in: url)) ?? ""
        unpushedCommits = Set(out.split(separator: "\n").map(String.init))
    }

    /// Opens Interactive Rebase with one commit's step already set. Squash and Fixup start one commit lower,
    /// so that the parent they join is in the list too.
    func requestQuickRebase(_ action: InteractiveRebaseAction, on commit: Commit) {
        guard let parentSHA = commit.parents.first else { return }
        let baseSHA: String
        if action == .squash || action == .fixup {
            guard let parent = commitIndexByID[parentSHA].map({ commits[$0] }), let grand = parent.parents.first,
                  !parent.isMerge else { return }
            baseSHA = grand
        } else {
            baseSHA = parentSHA
        }
        let base = commitIndexByID[baseSHA].map { commits[$0] }
            ?? Commit(sha: baseSHA, parents: [], refs: [], author: "", email: "", date: .distantPast, subject: "")
        activeSheet = .interactiveRebase(base, preset: [commit.sha: action])
    }

    /// True when the commit's parent is loaded, has its own parent and is not a merge: Squash and Fixup can join it.
    func canJoinParent(_ commit: Commit) -> Bool {
        guard !commit.isMerge, let parentSHA = commit.parents.first,
              let parent = commitIndexByID[parentSHA].map({ commits[$0] }) else { return false }
        return !parent.isMerge && !parent.parents.isEmpty
    }

    func saveRevisionDiffAsPatch(paths: [String], start: String, end: String) {
        guard let repo = url, !paths.isEmpty else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = paths.count == 1 ? "\((paths[0] as NSString).lastPathComponent).patch" : "changes.patch"
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        Task {
            do {
                try await PatchArchiveCommand.saveRevisionDiffAsPatch(paths: paths, start: start, end: end, saveTo: dest, in: repo)
            } catch {
                showFailure("Couldn’t Save the Patch", error)
            }
        }
    }

    /// A one-line question in an alert, for menu items that need a single value (Set URL…, Set Branch…).
    func askText(_ title: String, message: String, initial: String, confirm button: String) async -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        let field = NSTextField(string: initial)
        field.frame = NSRect(x: 0, y: 0, width: 320, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        guard await confirm(alert) else { return nil }
        return field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// One git call from a menu, then reload; a failure becomes a toast titled `failure`.
    func runMenuCommand(_ args: [String], failure: String) async {
        guard let url else { return }
        do {
            _ = try await withWatcherSuspended { try await Git.run(args, in: url) }
            await reload()
        } catch {
            showFailure(failure, error)
        }
    }

    func setPushURL(_ remote: Remote) async {
        guard let value = await askText(
            "Set Push URL", message: "Pushes to \(remote.name) go to this URL. Fetches keep using \(remote.url).",
            initial: remote.pushURL ?? remote.url, confirm: "Set URL"
        ), !value.isEmpty else { return }
        await runMenuCommand(RemoteCommand.setURLArgs(name: remote.name, url: value, isPush: true), failure: "Couldn’t Set the Push URL")
    }

    func setSubmoduleURL(_ submodule: Submodule) async {
        guard let value = await askText(
            "Set Submodule URL", message: "Where \(submodule.path) is fetched from.", initial: submodule.url, confirm: "Set URL"
        ), !value.isEmpty, value != submodule.url else { return }
        await runMenuCommand(Submodules.setURLArgs(path: submodule.path, url: value), failure: "Couldn’t Set the Submodule URL")
    }

    func setSubmoduleBranch(_ submodule: Submodule) async {
        guard let value = await askText(
            "Set Submodule Branch",
            message: "The branch Update from Remote Branch follows. Leave it empty for the remote’s default branch.",
            initial: submodule.branch, confirm: "Set Branch"
        ), value != submodule.branch else { return }
        await runMenuCommand(Submodules.setBranchArgs(path: submodule.path, branch: value), failure: "Couldn’t Set the Submodule Branch")
    }

    /// C# `DeinitSubmodule`: empties the folder and forgets the checkout; `.gitmodules` keeps the entry.
    func deinitSubmodule(_ submodule: Submodule) async {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Deinit \(submodule.path)?"
        alert.informativeText = "Its folder is emptied, and changes in it are lost. The submodule stays in .gitmodules; Initialize brings it back."
        alert.addButton(withTitle: "Deinit").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard await confirm(alert) else { return }
        await runMenuCommand(Submodules.deinitArgs(path: submodule.path), failure: "Couldn’t Deinit the Submodule")
    }

    /// C# `StashCM.ApplyFileChanges`: the stash's version of one file goes over the one in the worktree.
    func restoreFile(_ path: String, from stash: Stash, untracked: Bool) async {
        let alert = NSAlert()
        alert.messageText = "Restore \((path as NSString).lastPathComponent) from the Stash?"
        alert.informativeText = "The file in your working tree is replaced by its version in \(stash.name). The stash is kept."
        alert.addButton(withTitle: "Restore")
        alert.addButton(withTitle: "Cancel")
        guard await confirm(alert) else { return }
        await checkoutFile(path, at: untracked ? "\(stash.sha)^3" : stash.sha)
    }
}
