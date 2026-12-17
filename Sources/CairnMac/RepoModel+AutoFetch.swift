import Foundation
import GitCore

/// The background check for new commits, background fetch (C# `Repository.AutoFetchOnUIThread`)
/// and what the Fetch button shows about them.
extension RepoModel {
    /// nil when Fetch must open its sheet, also when the saved remote was renamed or deleted.
    var savedFetch: FetchOptions? {
        guard let saved = uiState.savedFetch else { return nil }
        if let name = saved.remote, !remotes.contains(where: { $0.name == name }) { return nil }
        return saved
    }

    func saveFetchOptions(_ options: FetchOptions?) {
        guard uiState.savedFetch != options else { return }
        uiState.savedFetch = options
        persistUIState()
        MenuCommandBridge.shared.refresh() // The menu says "Fetch" or "Fetch…".
    }

    /// Drives the dot on the Fetch button. It goes away by itself once any fetch or pull moves the refs.
    var hasCommitsToFetch: Bool {
        guard AppSettings.shared.value.backgroundFetch == .check, !outdatedRefs.isEmpty else { return false }
        let heads = remoteBranchHeads
        // Only what a click on Fetch would bring in.
        let prefix = "refs/remotes/" + (savedFetch?.remote.map { $0 + "/" } ?? "")
        return outdatedRefs.contains { $0.key.hasPrefix(prefix) && (heads[$0.key] ?? "") == $0.value }
    }

    private var remoteBranchHeads: [String: String] {
        Dictionary(branches.filter(\.isRemote).map { ($0.ref, $0.head) }) { $1 }
    }

    /// Shows the checkmark for two seconds and restarts the background interval.
    func fetchFinished() {
        lastFetchDate = .now
        fetchCheckmarkTask?.cancel()
        showsFetchCheckmark = true
        fetchCheckmarkTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            showsFetchCheckmark = false
        }
    }

    /// Fetches one by one, so each remote uses its own SSH key and one that is offline does not stop the rest.
    static func fetchAll(
        _ remotes: [Remote], prune: Bool = false, noTags: Bool = false, allowsPrompts: Bool, in url: URL
    ) async throws {
        var failure: (any Error)?
        for remote in remotes {
            try Task.checkCancellation()
            do {
                try await FetchCommand.fetch(
                    remote: remote.name, prune: prune, noTags: noTags, allowsPrompts: allowsPrompts, in: url
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failure = error
            }
        }
        if let failure { throw failure }
    }

    /// Leaves a remote out of background work, or takes it back in.
    func setSkipsBackgroundFetch(_ skips: Bool, for remote: Remote) async {
        guard let url else { return }
        autoFetchTask?.cancel() // It may be about to report this remote.
        do {
            try await withWatcherSuspended {
                try await RemoteCommand.setSkipsBackgroundFetch(skips, for: remote.name, in: url)
            }
            if skips {
                outdatedRefs = outdatedRefs.filter { !$0.key.hasPrefix("refs/remotes/\(remote.name)/") }
            } else {
                lastFetchDate = .distantPast
            }
            await reload()
        } catch {
            showFailure("Couldn’t Change the Remote", error)
        }
    }

    /// Runs while the repository is on screen. Checks often, so a tab that was away catches up soon.
    func autoFetchLoop() async {
        while !Task.isCancelled {
            await autoFetchIfDue()
            try? await Task.sleep(for: .seconds(30))
        }
    }

    private func autoFetchIfDue() async {
        let settings = AppSettings.shared.value
        guard settings.backgroundFetch != .off,
              Date.now.timeIntervalSince(lastFetchDate) >= Double(settings.backgroundFetchMinutes * 60),
              let url, !isQuickFetching, activeSheet == nil else { return }
        let remotes = remotes.filter { !$0.skipsBackgroundFetch }
        guard !remotes.isEmpty else { return }

        guard settings.backgroundFetch == .fetch else {
            var remoteHeads: [String: String] = [:]
            let finished = await runInBackground {
                for remote in remotes {
                    try Task.checkCancellation()
                    // A remote that can't be reached only has nothing to report; the Command Log has the reason.
                    let heads = (try? await RemoteHeads.load(remote: remote.name, in: url)) ?? [:]
                    remoteHeads.merge(heads) { $1 }
                }
            }
            guard self.url == url, finished || activeSheet == nil else { return }
            lastFetchDate = .now
            guard finished else { return }
            let local = remoteBranchHeads
            outdatedRefs = remoteHeads.filter { !$0.key.hasSuffix("/HEAD") && local[$0.key] != $0.value }
                .reduce(into: [:]) { $0[$1.key] = local[$1.key] ?? "" }
            return
        }

        isQuickFetching = true
        defer { isQuickFetching = false }
        let finished = await runInBackground { try await Self.fetchAll(remotes, allowsPrompts: false, in: url) }
        // Stopped by a sheet: leave the date alone so it runs again once the sheet is closed.
        guard self.url == url, finished || activeSheet == nil else { return }
        lastFetchDate = .now
        await reload()
        if finished { fetchFinished() }
    }

    /// False when it failed, took too long, or a sheet stopped it.
    private func runInBackground(_ work: @escaping @MainActor () async throws -> Void) async -> Bool {
        let task = Task { try await work() }
        autoFetchTask = task
        // A connection that died during sleep would otherwise hang here, and keep the Fetch button disabled.
        let timeout = Task {
            try await Task.sleep(for: .seconds(300))
            task.cancel()
        }
        defer {
            timeout.cancel()
            autoFetchTask = nil
        }
        if case .success = await task.result { return !task.isCancelled }
        return false
    }
}
