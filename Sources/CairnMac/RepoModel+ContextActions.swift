import AppKit
import GitCore
import SwiftUI

extension RepoModel {
    func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func copyCommitFullMessage(_ commit: Commit) async {
        guard let url else {
            copyToPasteboard(commit.subject)
            return
        }
        let raw = try? await Git.run(CommitDetailCommand.fullMessageArgs(for: commit.id), in: url)
        let full = raw?.trimmingCharacters(in: .whitespacesAndNewlines)
        copyToPasteboard((full?.isEmpty == false) ? full! : commit.subject)
    }

    func fileURL(for relativePath: String) -> URL? {
        url?.appendingPathComponent(relativePath)
    }

    func fileExistsOnDisk(_ relativePath: String) -> Bool {
        guard let fileURL = fileURL(for: relativePath) else { return false }
        return FileManager.default.fileExists(atPath: fileURL.path)
    }

    func openFile(_ relativePath: String) {
        guard let fileURL = fileURL(for: relativePath),
              FileManager.default.fileExists(atPath: fileURL.path) else { return }
        NSWorkspace.shared.open(fileURL)
    }

    func revealFile(_ relativePath: String) {
        guard let fileURL = fileURL(for: relativePath),
              FileManager.default.fileExists(atPath: fileURL.path) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
    }

    func checkoutDetached(_ revision: String) async {
        guard let url, await confirmLeavingCommits(for: revision) else { return }
        do {
            try await withSubmodulesFollowing {
                try await CheckoutCommand.checkoutDetached(revision, in: url)
            }
            await reload()
        } catch {
            showFailure("Couldn’t Checkout the Tag", error)
        }
    }

    func checkoutFile(_ path: String, at revision: String) async {
        guard let url else { return }
        do {
            try await withWatcherSuspended {
                try await CheckoutCommand.checkoutFile(path, at: revision, in: url)
            }
            await loadLocalChanges()
        } catch {
            showFailure("Couldn’t Restore the File", error)
        }
    }

    func assumeUnchanged(_ path: String) async {
        guard let url else { return }
        do {
            try await withWatcherSuspended {
                try await AssumeUnchangedCommand.setAssumeUnchanged(path, enabled: true, in: url)
            }
            await loadLocalChanges()
        } catch {
            localChangesError = error.localizedDescription
        }
    }

    func requestAssumeUnchanged() {
        guard url != nil, activeSheet == nil else { return }
        activeSheet = .assumeUnchanged
    }

    func requestApplyPatch() {
        guard url != nil, activeSheet == nil else { return }
        activeSheet = .applyPatch
    }

    func requestLFSTrack(pattern: String = "") {
        guard url != nil, activeSheet == nil else { return }
        activeSheet = .lfsTrack(pattern: pattern)
    }

    func requestLFSLocks() {
        guard url != nil, activeSheet == nil else { return }
        activeSheet = .lfsLocks(previewLocks: nil)
    }

    func requestGitFlowInit() {
        guard url != nil, activeSheet == nil else { return }
        activeSheet = .gitFlowInit
    }

    func requestGitFlowStart(_ type: GitFlowBranchType) {
        guard url != nil, activeSheet == nil else { return }
        activeSheet = .gitFlowStart(type)
    }

    func requestGitFlowFinish(_ branch: Branch, type: GitFlowBranchType) {
        guard url != nil, activeSheet == nil else { return }
        activeSheet = .gitFlowFinish(branch, type)
    }

    func requestCustomActions() {
        guard url != nil, activeSheet == nil else { return }
        activeSheet = .customActions
    }

    func requestStatistics() {
        guard url != nil, activeSheet == nil else { return }
        sidebarSelection = .statistics
    }

    func customActions(for scope: CustomActionScope) -> [CustomAction] {
        uiState.customActions.filter { $0.scope == scope }
    }

    func saveCustomActions(_ actions: [CustomAction]) {
        uiState.customActions = actions
        persistUIState()
    }

    func customActionContext(
        branch: Branch? = nil,
        remote: Remote? = nil,
        commit: Commit? = nil,
        tag: Tag? = nil,
        file: String? = nil
    ) -> CustomActionContext {
        CustomActionContext(
            repoPath: url?.path ?? "",
            currentBranch: currentBranch?.name,
            targetBranch: branch?.name,
            targetBranchFriendlyName: branch?.name,
            remote: remote?.name ?? branch?.remoteAndBranch?.remote,
            sha: commit?.id ?? tag?.sha,
            tag: tag?.name,
            file: file
        )
    }

    func runCustomAction(_ action: CustomAction, context: CustomActionContext) {
        activeSheet = .executeCustomAction(action, context)
    }

    func startBisect() async {
        guard let url else { return }
        do {
            let out = try await withWatcherSuspended {
                try await BisectCommand.start(in: url)
            }
            bisectMessage = out.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            await reload()
        } catch {
            showFailure("Couldn’t Start Bisect", error)
        }
    }

    func bisectGood(_ revision: String? = nil) async {
        guard let url else { return }
        do {
            let out = try await withWatcherSuspended {
                try await BisectCommand.markGood(revision, in: url)
            }
            bisectMessage = out.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            await reload()
        } catch {
            showFailure("Couldn’t Continue Bisect", error)
        }
    }

    func bisectBad(_ revision: String? = nil) async {
        guard let url else { return }
        do {
            let out = try await withWatcherSuspended {
                try await BisectCommand.markBad(revision, in: url)
            }
            bisectMessage = out.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            await reload()
        } catch {
            showFailure("Couldn’t Continue Bisect", error)
        }
    }

    func bisectSkip(_ revision: String? = nil) async {
        guard let url else { return }
        do {
            let out = try await withWatcherSuspended {
                try await BisectCommand.skip(revision, in: url)
            }
            bisectMessage = out.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            await reload()
        } catch {
            showFailure("Couldn’t Continue Bisect", error)
        }
    }

    func bisectReset() async {
        guard let url else { return }
        do {
            _ = try await withWatcherSuspended {
                try await BisectCommand.reset(in: url)
            }
            bisectMessage = ""
            await reload()
        } catch {
            showFailure("Couldn’t End Bisect", error)
        }
    }

    func runLFSAction(_ work: @escaping (URL, String) async throws -> Void) async {
        guard let url else { return }
        let remote = defaultRemoteName
        do {
            try await withWatcherSuspended {
                try await work(url, remote)
            }
            await reload()
        } catch {
            showFailure("Git LFS Failed", error)
        }
    }

    /// Offered in repositories that use LFS too: a clone can have the attributes without the hooks and filters.
    func installLFSHooks() async {
        await runLFSAction { url, _ in
            try await LFSCommand.install(in: url)
            self.showToast(AppToast(
                kind: .info, title: "Git LFS Is Ready", message: "Its hooks and filters are installed in this repository."
            ))
        }
    }

    func saveCommitAsPatch(_ commit: Commit) {
        guard let repo = url else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(commit.shortSHA).patch"
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        Task {
            do {
                try await PatchArchiveCommand.formatPatch(commit: commit.id, saveTo: dest, in: repo)
            } catch {
                showFailure("Couldn’t Save the Patch", error)
            }
        }
    }

    func saveLocalChangesAsPatch(_ changes: [LocalChange], isStaged: Bool) {
        guard let repo = url, !changes.isEmpty else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "changes.patch"
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        Task {
            do {
                try await PatchArchiveCommand.saveLocalChangesAsPatch(changes, isStaged: isStaged, saveTo: dest, in: repo)
            } catch {
                localChangesError = error.localizedDescription
            }
        }
    }

    /// Primary hosting service context for this repository (prefers `origin`, then first recognized remote).
    var primaryHostingContext: GitHostingContext? {
        if let origin = remotes.first(where: { $0.name == "origin" }), let ctx = origin.hostingContext {
            return ctx
        }
        return remotes.compactMap(\.hostingContext).first
    }

    /// The title of the menu item for a new pull request, nil when the branch is on no host that has them.
    func createPullRequestTitle(for branch: Branch) -> String? {
        if let route = pullRequestRoute(from: branch) { return "Create \(route.context.provider.pullRequestNoun)…" }
        guard let (remote, name) = pullRequestSource(of: branch), remote.createPullRequestURL(branch: name) != nil,
              let noun = remote.hostingContext?.provider.pullRequestNoun else { return nil }
        return "Create \(noun)…"
    }

    /// nil when Cairn cannot create one itself.
    func pullRequestRoute(from branch: Branch) -> PullRequestRoute? {
        Self.pullRequestSend == nil ? nil : PullRequestRoute(from: branch, remotes: remotes)
    }

    /// In Cairn where it can, else on the host's page.
    func createPullRequest(from branch: Branch) {
        guard let route = pullRequestRoute(from: branch) else { return createPullRequestInBrowser(from: branch) }
        activeSheet = .createPullRequest(NewPullRequestModel(route: route, branch: branch))
    }

    /// The branch has to be on the host.
    func createPullRequestInBrowser(from branch: Branch) {
        guard let url, let (remote, name) = pullRequestSource(of: branch) else { return }
        Task {
            guard let page = await PullRequestPage.url(for: name, on: remote, remotes: remotes, in: url) else { return }
            openInBrowser(page)
        }
    }

    func pullRequestSource(of branch: Branch) -> (Remote, String)? {
        guard let pair = branch.remoteAndBranch ?? branch.upstreamRemoteAndBranch,
              let remote = remotes.first(where: { $0.name == pair.remote }) else { return nil }
        return (remote, pair.branch)
    }

    /// After a push that made a new branch on the remote.
    func offerPullRequest(for branch: String, on remoteName: String) async {
        guard let url, let remote = remotes.first(where: { $0.name == remoteName }), let provider = remote.hostingContext?.provider,
              let page = await PullRequestPage.urlAfterPush(of: branch, to: remote, remotes: remotes, in: url) else { return }
        let ref = "refs/remotes/\(remoteName)/\(branch)"
        // The local one, so that what is committed later counts too.
        let source = branches.first { $0.isLocal && $0.upstream == ref } ?? branches.first { $0.ref == ref }
        showToast(AppToast(
            kind: .info, title: "Pushed \(branch)", message: "It is a new branch on \(remoteName).",
            action: .createPullRequest(page, noun: provider.pullRequestNoun, ref: source.flatMap { pullRequestRoute(from: $0) == nil ? nil : $0.ref })
        ))
    }
}
