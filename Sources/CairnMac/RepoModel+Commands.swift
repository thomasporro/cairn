import AppKit
import GitCore
import SwiftUI

/// Entry points of menus, shortcuts and the command palette; each checks its own preconditions.
extension RepoModel {
    /// Menu command entry points; each checks its own preconditions.
    func showPage(_ page: SidebarSelection) {
        guard url != nil else { return }
        sidebarSelection = page
    }

    func requestFocusCommitMessage() {
        guard url != nil else { return }
        sidebarSelection = .localChanges
        focusCommitMessageToken += 1
    }

    func requestSearchCommits() {
        guard url != nil else { return }
        openCommitSearch()
    }

    /// Context-aware ⌘F: routes to the active page's primary search/filter (or re-focuses Find in Diff if open).
    func requestFind() {
        guard url != nil else { return }
        if isFindingInDiff {
            focusDiffFindToken += 1
            return
        }
        switch page {
        case .localChanges:
            focusLocalChangesFilterToken += 1
        case .stashes:
            focusStashesFilterToken += 1
        default:
            openCommitSearch()
        }
    }

    func requestFindInDiff() {
        guard url != nil else { return }
        isFindingInDiff = true
        focusDiffFindToken += 1
    }

    func closeFindInDiff() {
        isFindingInDiff = false
        diffFindQuery = ""
    }

    func showCommitDetailTab(_ tab: CommitDetailTab) {
        guard url != nil else { return }
        if let page = openPullRequestPage {
            page.tab = tab.pullRequestTab
            return
        }
        if !isShowingHistory { showPage(.allBranches) }
        commitDetailTab = tab
    }

    func requestStepHunk(delta: Int) {
        if isShowingHistory { commitDetailTab = .changes }
        if delta > 0 { diffNextHunkToken += 1 } else { diffPreviousHunkToken += 1 }
    }

    func requestDiffLines(more: Bool) {
        if more { diffMoreLinesToken += 1 } else { diffFewerLinesToken += 1 }
    }

    func requestStepCommitFile(delta: Int) {
        if let page = openPullRequestPage {
            if page.tab == .conversation { page.tab = .files }
        } else {
            guard isShowingHistory else { return }
            commitDetailTab = .changes
        }
        if delta > 0 { nextCommitFileToken += 1 } else { previousCommitFileToken += 1 }
    }

    func parentSubject(_ sha: String) -> String? {
        commitIndexByID[sha].map { commits[$0].subject } ?? selectedCommitParentSubjects[sha]
    }

    func requestFindNext() {
        if isFindingInDiff {
            diffFindNextToken += 1
        } else if isSearchingCommits {
            stepCommitSearch(delta: 1)
        }
    }

    func requestFindPrevious() {
        if isFindingInDiff {
            diffFindPreviousToken += 1
        } else if isSearchingCommits {
            stepCommitSearch(delta: -1)
        }
    }

    func requestFocusSidebarFilter() {
        guard url != nil else { return }
        focusSidebarFilterToken += 1
    }

    func requestFetch() {
        guard url != nil, !remotes.isEmpty else { return }
        if let savedFetch {
            Task { await quickFetch(savedFetch) }
        } else {
            activeSheet = .fetch
        }
    }

    func requestPull() {
        guard url != nil, !remotes.isEmpty, currentBranch != nil else { return }
        activeSheet = .pull
    }

    func requestPush() {
        guard url != nil, !remotes.isEmpty, hasLocalBranches else { return }
        activeSheet = .push
    }

    func requestNewBranch() {
        guard url != nil else { return }
        requestCreateBranchFromHead()
    }

    func requestAddRemote() {
        guard url != nil else { return }
        activeSheet = .addRemote
    }

    func requestStash() {
        guard url != nil, !localChanges.isEmpty else { return }
        activeSheet = .stash(nil)
    }

    func requestCommandLog() {
        guard url != nil else { return }
        activeSheet = .commandLog
    }

    func requestReflog() {
        guard url != nil else { return }
        activeSheet = .reflog
    }

    func requestCleanup() {
        guard url != nil else { return }
        activeSheet = .cleanup
    }

    /// ⌘⇧↩ commit with auto-stage and ⌘⌥↩ commit & push (C# Hotkeys.Repo.CommitWithAutoStage / CommitAndPush).
    func commitFromShortcut(autoStage: Bool, push: Bool) async {
        guard url != nil else { return }
        if commitMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sidebarSelection = .localChanges
            commitValidationError = "Enter a commit message."
            return
        }
        commitValidationError = nil
        if !useAmend, staged.isEmpty, !(autoStage && !unstaged.isEmpty) {
            sidebarSelection = .localChanges
            pendingCommit = (autoStage, push)
            showConfirmEmptyCommit = true
            return
        }
        guard !isCommitting else { return }
        await confirmThenCommit(autoStage: autoStage, push: push)
    }

    /// ⌥↓ / ⌥↑ in History (C# Hotkeys.Repo.GoToParent / GoToChild).
    func selectParentCommit() {
        guard let commit = commits.first(where: { $0.id == selectedCommit }), let parent = commit.parents.first else { return }
        selectCommit(sha: parent)
    }

    func selectChildCommit() {
        guard let selected = selectedCommit,
              let child = commits.last(where: { $0.parents.contains(selected) }) else { return }
        selectedCommit = child.id
    }
}
