import AppKit
import GitCore
import SwiftUI

/// What to do about a commit without staged changes (C# `Models.ConfirmEmptyCommitResult`).
enum EmptyCommitChoice { case stageAll, stageSelected, commitNothing }

/// Local Changes: operations in progress, conflicts, staging, committing and discarding.
extension RepoModel {
    func continueInProgress() async {
        guard let url, let state = inProgressState else { return }
        do {
            try await withWatcherSuspended {
                try await InProgressCommand.continueOperation(state.operation, commitMessage: commitMessage, in: url)
            }
            commitMessage = ""
            localChangesError = nil
            await reload()
        } catch {
            localChangesError = "\(error)"
            await reload()
        }
    }

    func skipInProgress() async {
        guard let url, let state = inProgressState else { return }
        do {
            try await withWatcherSuspended {
                try await InProgressCommand.skipOperation(state.operation, in: url)
            }
            localChangesError = nil
            await reload()
        } catch {
            localChangesError = "\(error)"
            await reload()
        }
    }

    func abortInProgress() async {
        guard let url, let state = inProgressState else { return }
        do {
            try await withWatcherSuspended {
                try await InProgressCommand.abortOperation(state.operation, in: url)
            }
            localChangesError = nil
            await reload()
        } catch {
            localChangesError = "\(error)"
            await reload()
        }
    }

    func resolveConflict(_ changes: [LocalChange], side: ConflictSide) async {
        guard let url, !changes.isEmpty else { return }
        do {
            try await withWatcherSuspended {
                try await ConflictCommand.resolve(changes: changes, side: side, in: url)
            }
            localChangesError = nil
            await loadLocalChanges()
        } catch {
            localChangesError = "\(error)"
        }
    }

    func openExternalMergeTool(for change: LocalChange) async throws {
        guard let url else { return }
        let customCmd = AppSettings.shared.value.mergeToolCommand
        try await withWatcherSuspended {
            try await ConflictCommand.openExternalMergeTool(path: change.path, customCommand: customCmd, in: url)
        }
        await loadLocalChanges()
    }

    /// Writes the resolved file and stages it. Throws without touching the file when it changed on disk.
    func saveConflictResolution(
        _ document: ConflictDocument, resolutions: [ConflictResolution?], for change: LocalChange
    ) async throws {
        guard let url else { return }
        try await withWatcherSuspended {
            try await ConflictEditor.saveAndStage(document, resolutions: resolutions, change: change, in: url)
        }
        localChangesError = nil
        await loadLocalChanges()
    }

    func selectUnstaged(_ ids: Set<String>) {
        selectedUnstaged = ids
        if !ids.isEmpty {
            selectedStaged = []
        }
    }

    func selectStaged(_ ids: Set<String>) {
        selectedStaged = ids
        if !ids.isEmpty {
            selectedUnstaged = []
        }
    }

    func stageSelected() async {
        let targets = unstaged.filter { selectedUnstaged.contains($0.id) }
        await stage(targets)
    }

    func stageAll() async {
        await stage(SearchFilters.filterLocalChanges(unstaged, query: localChangesFilter))
    }

    func stage(_ requested: [LocalChange]) async {
        guard let url, !requested.isEmpty, !isStaging else { return }
        isStaging = true
        defer { isStaging = false }
        let targets = await ConflictCommand.stageable(requested, in: url)
        guard !targets.isEmpty else {
            localChangesError = "Resolve the conflict before staging."
            return
        }
        let removedIDs = Set(targets.map(\.id))
        let nextID = Staging.nextSelection(afterRemoving: removedIDs, from: unstaged)

        do {
            try await withWatcherSuspended {
                try await Staging.stage(targets, in: url)
            }
            localChangesError = nil
            await loadLocalChanges()
            if let nextID, unstaged.contains(where: { $0.id == nextID }) {
                selectUnstaged([nextID])
            } else {
                selectedUnstaged = []
            }
        } catch {
            localChangesError = "\(error)"
        }
    }

    func unstageSelected() async {
        let targets = staged.filter { selectedStaged.contains($0.id) }
        await unstage(targets)
    }

    func unstageAll() async {
        await unstage(SearchFilters.filterLocalChanges(staged, query: localChangesFilter))
    }

    func unstage(_ targets: [LocalChange]) async {
        guard let url, !targets.isEmpty, !isUnstaging else { return }
        let removedIDs = Set(targets.map(\.id))
        let nextID = Staging.nextSelection(afterRemoving: removedIDs, from: staged)
        isUnstaging = true
        defer { isUnstaging = false }

        do {
            try await withWatcherSuspended {
                try await Staging.unstage(targets, in: url)
            }
            localChangesError = nil
            await loadLocalChanges()
            if let nextID, staged.contains(where: { $0.id == nextID }) {
                selectStaged([nextID])
            } else {
                selectedStaged = []
            }
        } catch {
            localChangesError = "\(error)"
        }
    }

    func setAmend(_ enabled: Bool) async {
        guard let url else {
            useAmend = false
            return
        }
        useAmend = enabled
        if enabled {
            do {
                commitMessage = try await CommitCommand.loadFullMessage(in: url)
                amendedMessage = commitMessage
                commitValidationError = nil
                await loadLocalChanges()
            } catch {
                useAmend = false
                localChangesError = "No commits to amend."
            }
        } else {
            commitMessage = ""
            applyLocalChanges(localChanges)
        }
    }

    /// HEAD moved while amending. Keeps a message the user edited.
    func stopAmending() {
        useAmend = false
        if commitMessage == amendedMessage { commitMessage = "" }
    }

    func requestCommit() async {
        guard !isCommitting else { return }
        if commitMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            commitValidationError = "Enter a commit message."
            return
        }
        commitValidationError = nil

        if !useAmend && staged.isEmpty {
            pendingCommit = (autoStage: false, push: false)
            showConfirmEmptyCommit = true
            return
        }

        await confirmThenCommit(autoStage: false, push: false)
    }

    func commitWarnings(autoStage: Bool) -> [String] {
        CommitWarnings.messages(
            isDetachedHead: isDetachedHead,
            changes: autoStage ? staged + unstaged : staged,
            filter: localChangesFilter
        )
    }

    /// Commits, or asks first when there is something to warn about.
    func confirmThenCommit(autoStage: Bool, push: Bool) async {
        pendingCommit = (autoStage, push)
        // With conflicts, auto-stage is refused anyway: don't ask first.
        if !commitWarnings(autoStage: autoStage).isEmpty, !(autoStage && hasConflicts) {
            sidebarSelection = .localChanges
            showConfirmCommit = true
            return
        }
        await runPendingCommit()
    }

    /// Nothing was staged: stages what the person chose and commits, then pushes if that was asked for.
    func commitAfterStaging(_ choice: EmptyCommitChoice) async {
        switch choice {
        case .stageAll:
            pendingCommit.autoStage = true
        case .stageSelected:
            localChangesError = nil
            await stageSelected()
            guard localChangesError == nil, !staged.isEmpty else { return }
            pendingCommit.autoStage = false
        case .commitNothing:
            pendingCommit.autoStage = false
        }
        await runPendingCommit()
    }

    func runPendingCommit() async {
        let pending = pendingCommit
        await performCommit(stageAllFirst: pending.autoStage)
        if pending.push, localChangesError == nil, !remotes.isEmpty {
            activeSheet = .push
        }
    }

    func performCommit(stageAllFirst: Bool) async {
        guard let url, !isCommitting else { return }
        if stageAllFirst, hasConflicts {
            localChangesError = "Resolve all conflicts before you stage everything and commit."
            return
        }
        isCommitting = true
        defer { isCommitting = false }
        // Before git runs, so a failing hook does not lose the message.
        uiState.addRecentCommitMessage(commitMessage)
        persistUIState()

        do {
            try await withWatcherSuspended {
                if stageAllFirst && !unstaged.isEmpty {
                    try await Staging.stage(unstaged, in: url)
                }
                try await CommitCommand.commit(
                    message: commitMessage,
                    amend: useAmend,
                    signOff: uiState.signsOffCommits,
                    noVerify: uiState.skipsCommitHooks,
                    resetAuthor: amendOptions.resetAuthor,
                    in: url
                )
            }
            commitMessage = ""
            useAmend = false
            commitValidationError = nil
            localChangesError = nil
            await reload()
        } catch {
            localChangesError = "\(error)"
        }
    }

    func clearRecentCommitMessages() {
        uiState.clearRecentCommitMessages()
        persistUIState()
    }

    func setCommitOption(_ option: WritableKeyPath<RepoUIState, Bool>, _ isOn: Bool) {
        uiState[keyPath: option] = isOn
        persistUIState()
    }

    func discard(_ targets: [LocalChange]) async {
        guard let url, !targets.isEmpty else { return }
        let removedIDs = Set(targets.map(\.id))
        let nextID = Staging.nextSelection(afterRemoving: removedIDs, from: unstaged)

        do {
            try await withWatcherSuspended {
                try await DiscardCommand.discard(targets, in: url)
            }
            localChangesError = nil
            await loadLocalChanges()
            if let nextID, unstaged.contains(where: { $0.id == nextID }) {
                selectUnstaged([nextID])
            } else {
                selectedUnstaged = []
            }
        } catch {
            localChangesError = "\(error)"
        }
    }
}
