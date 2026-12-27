import AppKit
import GitCore
import SwiftUI

/// Checking out, and jumping to a commit or branch in History.
extension RepoModel {
    func requestCreateBranchFromHead() {
        if let current = currentBranch {
            activeSheet = .createBranch(.branch(current))
        } else if let headCommit = headSHA.flatMap({ commitIndexByID[$0] }).map({ commits[$0] }) ?? commits.first {
            activeSheet = .createBranch(.commit(headCommit))
        }
    }

    /// Asks before a checkout that leaves commits no branch or tag holds. True when it can go on.
    /// An alert, because it also has to open over the checkout sheets.
    func confirmLeavingCommits(for target: String) async -> Bool {
        guard let url, isDetachedHead else { return true }
        // Ask when git can't tell, too.
        let count = try? await UnreachableCommits.count(leavingFor: target, in: url)
        guard count != 0 else { return true }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = switch count {
        case 1: "Leave 1 Commit Behind?"
        case let count?: "Leave \(count) Commits Behind?"
        case nil: "Leave Commits Behind?"
        }
        alert.informativeText = "Your latest commits are not on any branch or tag. After this checkout you can only find them in the reflog. To keep them, cancel and create a branch first."
        alert.addButton(withTitle: "Checkout Anyway").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        return await confirm(alert)
    }

    /// Asks before overwriting local branch `name` would lose commits no other branch, tag or remote has.
    func confirmOverwriting(branch name: String, with target: String) async -> Bool {
        guard let url else { return true }
        // Ask when git can't tell, too.
        let count = try? await UnreachableCommits.count(overwriting: name, with: target, in: url)
        guard count != 0 else { return true }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = switch count {
        case 1: "Overwrite “\(name)” and Lose 1 Commit?"
        case let count?: "Overwrite “\(name)” and Lose \(count) Commits?"
        case nil: "Overwrite “\(name)” and Lose Its Commits?"
        }
        alert.informativeText = "Only your local “\(name)” has these commits. After this you can only find them in the reflog. To keep them, cancel and use another branch name."
        let overwrite = alert.addButton(withTitle: "Overwrite Branch")
        overwrite.hasDestructiveAction = true
        // Return must not lose commits.
        overwrite.keyEquivalent = ""
        alert.addButton(withTitle: "Cancel")
        return await confirm(alert)
    }

    /// True for the first button.
    func confirm(_ alert: NSAlert) async -> Bool {
        // Test runs stay behind the user's windows, so Cairn has no key or main window; a modal alert would wait forever.
        let testWindow = TestRun.isActive ? NSApp.windows.first { $0.isVisible && $0.canBecomeMain && !$0.isSheet } : nil
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow ?? testWindow else { return alert.runModal() == .alertFirstButtonReturn }
        return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
    }

    private func linkedWorktree(forBranch branchName: String) -> Worktree? {
        worktrees.first(where: { !$0.isDetached && $0.branchName == branchName })
    }

    func requestCheckout(_ branch: Branch) {
        if branch.isRemote {
            let target = CommitCheckoutResolver.resolve(remoteBranch: branch, branches: branches)
            applyCheckoutTarget(target)
            return
        }
        guard !branch.isCurrent else { return }
        if let occupied = linkedWorktree(forBranch: branch.name) {
            showToast(
                AppToast(
                    checkoutError: CheckoutErrorFormatter.worktreeOccupied(
                        branchName: branch.name,
                        worktreePath: occupied.path,
                        currentBranch: currentBranch?.name
                    )
                )
            )
            return
        }
        if !localChanges.isEmpty {
            activeSheet = .checkout(branch)
            return
        }
        guard let url else { return }
        let targetBranchName = branch.name
        let stayingBranchName = currentBranch?.name
        Task {
            guard await confirmLeavingCommits(for: branch.ref) else { return }
            do {
                try await withSubmodulesFollowing {
                    try await CheckoutCommand.checkoutBranch(targetBranchName, in: url)
                }
                await reload()
            } catch {
                showToast(
                    AppToast(
                        checkoutError: CheckoutErrorFormatter.format(
                            branchName: targetBranchName,
                            currentBranch: stayingBranchName,
                            rawError: "\(error)"
                        )
                    )
                )
            }
        }
    }

    func requestCheckout(commit: Commit) {
        let target = CommitCheckoutResolver.resolve(
            commit: commit,
            branches: branches,
            classifier: refClassifier,
            isBisecting: bisectState != nil
        )
        applyCheckoutTarget(target)
    }

    func requestCheckout(badge: CommitRefBadge, on commit: Commit) {
        if let target = CommitCheckoutResolver.resolve(
            badge: badge,
            on: commit,
            branches: branches,
            isBisecting: bisectState != nil
        ) {
            applyCheckoutTarget(target)
        } else {
            requestCheckout(commit: commit)
        }
    }

    func requestCheckoutAndFastForward(local: Branch, remote: Branch) {
        if let occupied = linkedWorktree(forBranch: local.name) {
            showToast(
                AppToast(
                    checkoutError: CheckoutErrorFormatter.worktreeOccupied(
                        branchName: local.name,
                        worktreePath: occupied.path,
                        currentBranch: currentBranch?.name
                    )
                )
            )
            return
        }
        activeSheet = .checkoutAndFastForward(local: local, remote: remote)
    }

    private func applyCheckoutTarget(_ target: CommitCheckoutTarget) {
        switch target {
        case .noAction:
            return
        case .checkoutLocal(let branch):
            requestCheckout(branch)
        case .checkoutAndFastForward(let local, let remote):
            requestCheckoutAndFastForward(local: local, remote: remote)
        case .createFromRemote(let remote):
            activeSheet = .checkout(remote)
        case .checkoutDetached(let commit):
            activeSheet = .checkoutDetached(commit)
        }
    }

    /// Accepts a full or abbreviated SHA (blame prints short ones).
    /// If the commit is older than the currently loaded page, loads additional pages until found.
    func selectCommit(sha: String) {
        guard !sha.isEmpty else { return }
        navigateCommitTask?.cancel()
        navigateCommitTask = nil

        if selectLoadedCommitIfPresent(sha: sha) {
            return
        }

        guard hasMoreCommits else { return }
        let keyBefore = historyKey
        navigateCommitTask = Task { [weak self] in
            guard let self else { return }
            let maxPages = 15
            for _ in 0..<maxPages {
                guard !Task.isCancelled, self.historyKey == keyBefore, self.hasMoreCommits else { return }
                while self.isLoadingMoreCommits && !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(50))
                }
                guard !Task.isCancelled, self.historyKey == keyBefore else { return }
                if self.selectLoadedCommitIfPresent(sha: sha) { return }
                await self.loadMoreCommits()
                guard !Task.isCancelled, self.historyKey == keyBefore else { return }
                if self.selectLoadedCommitIfPresent(sha: sha) { return }
            }
        }
    }

    private func selectLoadedCommitIfPresent(sha: String) -> Bool {
        if commitIndexByID[sha] != nil {
            selectedCommit = sha
            scrollToCommitToken += 1
            return true
        }
        if let commit = commits.first(where: { $0.id.hasPrefix(sha) }) {
            selectedCommit = commit.id
            scrollToCommitToken += 1
            return true
        }
        return false
    }

    /// Highlights the branch's tip commit in the full history graph without filtering it.
    func navigateToBranch(_ branch: Branch) {
        if sidebarSelection != .branch(branch.id) {
            sidebarSelection = .branch(branch.id)
        }
        if !branch.head.isEmpty {
            selectCommit(sha: branch.head)
            return
        }
        if let commit = commits.first(where: { $0.refs.contains(branch.name) }) {
            selectedCommit = commit.id
            scrollToCommitToken += 1
        }
    }

    func navigateToBranch(ref: String) {
        guard let branch = branches.first(where: { $0.ref == ref }) else { return }
        navigateToBranch(branch)
    }

    func navigateToTag(name: String) {
        guard let tag = tags.first(where: { $0.name == name }) else { return }
        if sidebarSelection != .tag(name) {
            sidebarSelection = .tag(name)
        }
        selectCommit(sha: tag.sha)
    }

    var visibleStashes: [Stash] {
        let trimmed = stashSearchFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return stashes }
        return stashes.filter {
            $0.message.localizedCaseInsensitiveContains(trimmed)
                || $0.name.localizedCaseInsensitiveContains(trimmed)
        }
    }

    var activeStashDiffTarget: DiffTarget? {
        guard let selectedStashChange,
              let item = stashChanges.first(where: { $0.id == selectedStashChange }) else {
            return nil
        }
        return item.diffTarget
    }
}
