import AppKit
import GitCore

/// Several commits selected in History.
extension RepoModel {
    enum CommitClick {
        case only, toggle, extend

        @MainActor static var current: CommitClick {
            let modifiers = NSApp.currentEvent?.modifierFlags ?? []
            return modifiers.contains(.command) ? .toggle : modifiers.contains(.shift) ? .extend : .only
        }
    }

    var isHistoryLimitedToMatches: Bool {
        isSearchingCommits && hasRunCommitSearch && searchError == nil && searchFilterGraph
    }

    /// The commits listed in History, newest first.
    var historyRows: [Commit] { isHistoryLimitedToMatches ? searchResults : commits }

    /// Nil when one commit or none is selected. Commits a search hides are left out: no command may touch what is not shown.
    var selectedBatch: CommitBatch? {
        let ids = commitSelection.several
        guard !ids.isEmpty else { return nil }
        let chosen = isHistoryLimitedToMatches
            ? searchResults.filter { ids.contains($0.id) }
            : ids.compactMap { commitIndexByID[$0] }.sorted().map { commits[$0] }
        return chosen.count > 1 ? CommitBatch(chosen) : nil
    }

    func click(_ commit: Commit, _ click: CommitClick) {
        switch click {
        case .only: selectedCommit = commit.id
        case .toggle: commitSelection.toggle(commit.id, in: historyRows.map(\.id))
        case .extend: commitSelection.extend(to: commit.id, in: historyRows.map(\.id))
        }
    }

    func squashBase(of batch: CommitBatch) -> Commit? {
        guard currentBranch != nil else { return nil }
        return batch.squashBase(in: commits, index: commitIndexByID, head: headCommitID)
    }

    func savePatches(_ batch: CommitBatch) {
        guard let repo = url else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Save"
        panel.message = "Choose a folder for \(batch.commits.count) patch files."
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        Task {
            do {
                try await batch.savePatches(to: folder, in: repo)
            } catch {
                showFailure("Couldn’t Save the Patches", error)
            }
        }
    }

    func copyMessages(of batch: CommitBatch) async {
        guard let url else { return }
        do {
            copyToPasteboard(try await batch.messages(in: url))
        } catch {
            showFailure("Couldn’t Copy the Messages", error)
        }
    }
}
