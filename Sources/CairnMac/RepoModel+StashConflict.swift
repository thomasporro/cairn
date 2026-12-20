import AppKit
import GitCore

/// A stash put back with conflicts: found from git while files conflict, remembered after, until the
/// stash is dropped or HEAD moves. Not in C#, which only shows git's message.
extension RepoModel {
    /// "Branch" and "Your Changes" for a stash conflict, where git's Mine is the branch.
    var conflictSideNames: ConflictSideNames {
        stashConflict != nil && inProgressState == nil ? .stash : .standard
    }

    /// Git cannot name the stash a conflict came from; Cairn can.
    func conflictSideLabels() async -> (mine: ConflictSideLabel, theirs: ConflictSideLabel)? {
        guard let url else { return nil }
        var labels = await ConflictCommand.sideLabels(in: url)
        if let stash = stashConflict, inProgressState == nil {
            labels.theirs = ConflictSideLabel(name: stash.name, subject: stash.subject)
        }
        return labels
    }

    func refreshStashConflict() async {
        guard let url else { return }
        var found: Stash?
        if hasConflicts, inProgressState == nil {
            found = try? await StashConflict.find(among: stashes, in: url)
            // A newer reload may have cleared the conflicts meanwhile (Cancel Reapply): the stash found is stale.
            if !hasConflicts { found = nil }
        }
        let record = StashConflictRecord.next(current: uiState.stashConflict, found: found, head: headSHA, stashes: stashes)
        if record != uiState.stashConflict {
            uiState.stashConflict = record
            persistUIState()
        }
        stashConflict = record.flatMap { record in stashes.first { $0.sha == record.stashSHA } }
    }

    /// Kept even for a conflict git cannot trace back to the stash, such as a file the stash deletes.
    func recordStashConflict(_ record: StashConflictRecord) {
        guard !record.stashSHA.isEmpty, !record.headSHA.isEmpty else { return }
        uiState.stashConflict = record
        persistUIState()
    }

    /// Goes back to the branch as it was before the stash was put back. The stash is kept.
    func cancelStashReapply() async {
        guard let url, let stash = stashConflict else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Cancel Reapplying “\(stash.subject)”?"
        alert.informativeText = "The files it changes go back to how \(currentBranch.map { "“\($0.name)”" } ?? "HEAD") has them. Its changes stay in the stash, but edits you made to these files since then are lost."
        let cancelReapply = alert.addButton(withTitle: "Cancel Reapply")
        cancelReapply.hasDestructiveAction = true
        // Return must not lose edits.
        cancelReapply.keyEquivalent = ""
        alert.addButton(withTitle: "Keep Resolving")
        guard await confirm(alert) else { return }
        do {
            try await withWatcherSuspended {
                try await StashConflict.cancelReapply(stash, in: url)
            }
            uiState.stashConflict = nil
            persistUIState()
            await reload()
        } catch {
            await reload()
            showFailure("Couldn’t Cancel the Reapply", error)
        }
    }

    func dropConflictStash() async {
        guard let url, let stash = stashConflict else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Drop “\(stash.subject)”?"
        alert.informativeText = "Its changes are in your working tree now. You can’t get the stash back afterwards."
        alert.addButton(withTitle: "Drop Stash").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard await confirm(alert) else { return }
        do {
            try await withWatcherSuspended {
                // Names shift when a stash is pushed or dropped elsewhere; the SHA does not.
                guard let current = try await StashList.load(in: url).first(where: { $0.sha == stash.sha }) else { return }
                try await StashCommand.drop(name: current.name, in: url)
            }
            await reload()
        } catch {
            await reload()
            showFailure("Couldn’t Drop the Stash", error)
        }
    }

    /// Hides the banner and leaves the stash in the Stashes list.
    func keepConflictStash() {
        uiState.stashConflict = nil
        persistUIState()
        stashConflict = nil
    }
}
