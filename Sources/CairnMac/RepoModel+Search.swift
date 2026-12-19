import AppKit
import GitCore
import SwiftUI

/// Commit search: open, run, step through matches.
extension RepoModel {
    func openCommitSearch() {
        if sidebarSelection == .localChanges || sidebarSelection == .stashes || sidebarSelection == .statistics {
            sidebarSelection = .allBranches
        }
        isSearchingCommits = true
        focusSearchToken += 1
    }

    func toggleCommitSearch() {
        if isSearchingCommits {
            closeCommitSearch()
        } else {
            openCommitSearch()
        }
    }

    func closeCommitSearch() {
        commitSearchTask?.cancel()
        commitSearchTask = nil
        isSearchingCommits = false
        isSearchingCommitResults = false
        searchQuery = ""
        searchResults = []
        searchMatchIndex = nil
        searchError = nil
        lastExecutedSearchKey = ""
        searchFilterGraph = false
        hasRunCommitSearch = false
    }

    var currentSearchKey: String {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(searchMode.rawValue)|\(searchOnlyCurrentBranch)|\(searchCaseSensitive)|\(searchUseRegex)|\(trimmed)"
    }

    func stepCommitSearch(delta: Int) {
        let count = searchResults.count
        guard count > 0 else { return }
        let next: Int
        if let current = searchMatchIndex, searchResults.indices.contains(current) {
            next = (current + delta + count) % count
        } else {
            next = delta >= 0 ? 0 : count - 1
        }
        searchMatchIndex = next
        selectCommit(sha: searchResults[next].sha)
    }

    func runCommitSearch(selectFirstMatch: Bool = true) async {
        commitSearchTask?.cancel()
        guard let url else { return }
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            searchResults = []
            searchMatchIndex = nil
            searchError = nil
            lastExecutedSearchKey = ""
            hasRunCommitSearch = false
            isSearchingCommitResults = false
            return
        }
        recentCommitSearches = SearchFilters.recordRecentQuery(trimmed, into: recentCommitSearches)
        let mode = searchMode
        let onlyCurrent = searchOnlyCurrentBranch
        let caseSensitive = searchCaseSensitive
        let useRegex = searchUseRegex
        let executedKey = "\(mode.rawValue)|\(onlyCurrent)|\(caseSensitive)|\(useRegex)|\(trimmed)"
        isSearchingCommitResults = true
        searchError = nil

        let task = Task { [weak self] in
            guard let self else { return }
            do {
                let results = try await CommitSearch.search(
                    query: trimmed,
                    mode: mode,
                    onlyCurrentBranch: onlyCurrent,
                    caseSensitive: caseSensitive,
                    useRegex: useRegex,
                    in: url
                )
                guard !Task.isCancelled else { return }
                self.searchResults = results
                self.searchError = nil
                self.lastExecutedSearchKey = executedKey
                self.hasRunCommitSearch = true
                self.isSearchingCommitResults = false
                if results.isEmpty {
                    self.searchMatchIndex = nil
                } else if let selected = self.selectedCommit,
                          let existingIdx = results.firstIndex(where: { $0.id == selected }) {
                    self.searchMatchIndex = existingIdx
                } else {
                    self.searchMatchIndex = 0
                    if selectFirstMatch {
                        self.selectCommit(sha: results[0].sha)
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.searchResults = []
                self.searchMatchIndex = nil
                self.searchError = Self.friendlySearchError(error, useRegex: useRegex)
                self.lastExecutedSearchKey = executedKey
                self.hasRunCommitSearch = true
                self.isSearchingCommitResults = false
            }
        }
        commitSearchTask = task
        await task.value
    }

    private static func friendlySearchError(_ error: Error, useRegex: Bool) -> String {
        let raw = "\(error)"
        if useRegex && (raw.localizedCaseInsensitiveContains("regex")
            || raw.localizedCaseInsensitiveContains("invalid")
            || raw.localizedCaseInsensitiveContains("parenthes")
            || raw.localizedCaseInsensitiveContains("bracket")) {
            return "Invalid regular expression"
        }
        return "Unable to search commits"
    }
}
