import GitCore
import SwiftUI

struct PullRequestCheckoutRequest {
    let item: PullRequest
    let context: GitHostingContext
    let plan: PullRequestCheckout
    let asWorktree: Bool
    /// Merges the target in afterwards, for the conflicts.
    let resolves: Bool
}

/// Checking out a pull request. `PullRequestCheckout` in GitCore decides which branch and which remote.
extension RepoModel {
    /// Gets the commits first. The sheet opens only when there is something to choose or to tell.
    func checkOut(_ item: PullRequest, on context: GitHostingContext, asWorktree: Bool? = nil, resolves: Bool = false) async {
        guard let url, preparingCheckout == nil, let base = PullRequestChanges.remote(of: context, in: remotes) else { return }
        preparingCheckout = item.number
        defer { preparingCheckout = nil }
        do {
            var item = item, access: PullRequestAccess?, refspec = ""
            // A branch of the repository needs only git.
            if item.isFromFork || item.state == .merged || item.state == .closed {
                guard let send = Self.pullRequestSend, let provider = try await PullRequests.provider(
                    for: currentBranch, remotes: remotes, allowsPrompts: true, in: url, send: send
                ), provider.context == context else {
                    throw PullRequestError.validation(message: "The current branch belongs to another repository on the host. Check out a branch of \(context.webURL.path().dropFirst()).")
                }
                item = try await provider.get(item.number)
                access = provider.hasAccount ? try await provider.access(item.number) : nil
                guard let ref = provider.refspec(item) else { throw PullRequestError.notFound }
                refspec = ref
            }
            let plan = try await PullRequestCheckout.prepare(
                item, access: access, refspec: refspec, base: base, remotes: remotes, branches: branches, in: url, fetch: pullRequestFetch
            )
            guard self.url == url else { return }
            let asWorktree = !resolves && (asWorktree ?? uiState.checksOutPullRequestsInWorktree)
            let isCurrent = currentBranch?.name == plan.localName
            if let folder = isCurrent ? (asWorktree ? url.path : nil) : linkedWorktree(forBranch: plan.localName)?.path {
                return showToast(AppToast(checkoutError: CheckoutErrorFormatter.worktreeOccupied(
                    branchName: plan.localName, worktreePath: folder, currentBranch: currentBranch?.name
                )))
            }
            if isCurrent, !resolves, !plan.isDiverged, plan.existing?.behind == 0 {
                return showToast(AppToast(kind: .info, title: "\(item.reference) Is Already Checked Out", message: "\(plan.localName) has all its commits."))
            }
            let request = PullRequestCheckoutRequest(item: item, context: context, plan: plan, asWorktree: asWorktree, resolves: resolves)
            if asWorktree || plan.needsSheet || !localChanges.isEmpty {
                activeSheet = .checkOutPullRequest(request)
            } else {
                _ = try await run(request)
            }
        } catch {
            showFailure("Couldn’t Check Out \(item.reference)", error)
        }
    }

    private var pullRequestFetch: PullRequestChanges.Fetch { PullRequestPageModel.testFetch ?? PullRequestChanges.fetch }

    /// False when the user stopped it.
    func run(
        _ request: PullRequestCheckoutRequest, overwrites: Bool = false, worktree: String? = nil, localChanges: DealWithLocalChanges = .doNothing
    ) async throws -> Bool {
        guard let url else { return false }
        let plan = request.plan, item = request.item
        if worktree == nil, !(await confirmLeavingCommits(for: plan.target)) { return false }
        if overwrites, !(await confirmOverwriting(branch: plan.localName, with: plan.target)) { return false }
        let fetch = pullRequestFetch
        do {
            if let worktree {
                try await withWatcherSuspended { try await plan.run(overwrites: overwrites, worktree: worktree, in: url, fetch: fetch) }
            } else {
                try await withSubmodulesFollowing { try await plan.run(overwrites: overwrites, localChanges: localChanges, in: url, fetch: fetch) }
            }
        } catch {
            // The remote of a fork can be there now.
            await reload()
            throw error
        }
        await reload()
        // Local changes that conflict come first, and `withSubmodulesFollowing` has said so.
        if request.resolves, !hasConflicts {
            await mergeTarget(request)
            return true
        }
        showToast(AppToast(
            kind: .info, title: "Checked Out \(item.reference)", message: worktree.map { "\(plan.localName) is in \(($0 as NSString).abbreviatingWithTildeInPath)." } ?? "You are on \(plan.localName)."
        ))
        return true
    }

    private func mergeTarget(_ request: PullRequestCheckoutRequest) async {
        guard let url, let base = PullRequestChanges.remote(of: request.context, in: remotes) else { return }
        let plan = request.plan, item = request.item
        var failure: (any Error)?
        do {
            let fetch = pullRequestFetch
            try await withSubmodulesFollowing { try await PullRequestCheckout.mergeTarget(item.target.name, from: base.name, in: url, fetch: fetch) }
        } catch { failure = error }
        await reload()
        if hasConflicts || isMergeInProgress {
            sidebarSelection = .localChanges
            showToast(AppToast(kind: .info, title: "Resolve the Conflicts with \(item.target.name)", message: "Then commit the merge and push \(plan.localName) to update \(item.reference)."))
        } else if let failure {
            showFailure("Checked Out \(item.reference), but Couldn’t Merge \(item.target.name)", failure)
        } else {
            showToast(AppToast(kind: .info, title: "Merged \(item.target.name) into \(plan.localName)", message: "There were no conflicts. Push it to update \(item.reference)."))
        }
    }
}

struct CheckoutPullRequestSheet: View {
    let request: PullRequestCheckoutRequest
    let model: RepoModel
    let onDismiss: () -> Void
    @State private var asWorktree = false
    @State private var path = ""
    @State private var overwrites = false
    @State private var localChangesAction = DealWithLocalChanges.stashAndReapply
    @State private var isRunning = false
    @State private var errorMessage: String?

    private var item: PullRequest { request.item }
    private var plan: PullRequestCheckout { request.plan }
    private var choosesPlace: Bool { !request.resolves && !isCurrent }
    private var asksAboutChanges: Bool { !asWorktree && !model.localChanges.isEmpty }
    private var isCurrent: Bool { model.currentBranch?.name == plan.localName }

    var body: some View {
        let isTaken = asWorktree && FileManager.default.fileExists(atPath: path)
        SheetShell(
            title: "Check Out Pull Request", subtitle: "\(item.reference) \(item.title)", symbol: "arrow.triangle.pull",
            gridArea: "checkoutPullRequestSheet", onCancel: isRunning ? nil : onDismiss
        ) {
            SheetRefFlowCard(
                sourceLabel: "Source", sourceName: item.sourceName, sourceKind: .remoteBranch,
                targetLabel: "Local Branch", targetName: plan.localName, targetKind: .localBranch
            )
            if choosesPlace || asksAboutChanges || plan.isDiverged { SheetSection {
                if choosesPlace {
                    SheetRow("Check Out In") {
                        Picker("Check Out In", selection: $asWorktree) {
                            Text("This Folder").tag(false)
                            Text("New Worktree").tag(true)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .zoomDrawn()
                        .frame(width: Layout.sheetFieldWidth)
                    }
                }
                if asWorktree {
                    SheetRowDivider()
                    SheetRow("Folder") {
                        TextField("Folder", text: $path)
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .frame(width: Layout.sheetFieldWidth)
                    }
                } else if asksAboutChanges {
                    if choosesPlace { SheetRowDivider() }
                    SheetRow("Local Changes") {
                        Picker("Local Changes", selection: $localChangesAction) {
                            Text("Leave Changes").tag(DealWithLocalChanges.doNothing)
                            Text("Stash and Reapply").tag(DealWithLocalChanges.stashAndReapply)
                            Text("Discard").tag(DealWithLocalChanges.discard)
                        }
                        .sheetPopup()
                    }
                }
                if plan.isDiverged, let existing = plan.existing {
                    if choosesPlace || asksAboutChanges { SheetRowDivider() }
                    SheetToggleRow(
                        "Overwrite existing branch",
                        subtitle: "\(plan.localName) has \(commits(existing.ahead)) that the pull request does not have, and lacks \(existing.behind). Off: it stays as it is.",
                        warning: "Replaces the commits of your local branch.", isOn: $overwrites
                    )
                }
            } }
            switch plan.place {
            case .remote: EmptyView()
            case .newRemote(let name, _):
                SheetBanner(kind: .info, message: "Cairn adds the fork as the remote “\(name)”, so that you can push to the pull request.")
            case .copy(let reason):
                SheetBanner(kind: .info, message: reason.text)
            }
            if isTaken { SheetBanner(kind: .warning, message: "A file or folder already exists at this path.") }
            if let errorMessage { SheetBanner(kind: .error, message: errorMessage) }
        } footer: {
            if isRunning { ProgressView().controlSize(Zoom.controlSize(.small)).accessibilityLabel("Checking Out") }
            Spacer()
            Button("Cancel", role: .cancel, action: onDismiss)
                .buttonStyle(.secondaryGlass)
                .sheetKey(.cancelSheet)
            Button(request.resolves ? "Check Out and Resolve" : "Check Out", action: submit)
                .zoomedButtonStyle(.glassProminent)
                .sheetKey(.confirmSheet)
                .disabled(asWorktree && (isTaken || !path.hasPrefix("/")))
        }
        .disabled(isRunning)
        .onAppear {
            guard path.isEmpty else { return }
            (asWorktree, path) = (request.asWorktree, model.suggestedWorktreePath(for: plan.localName))
        }
    }

    private func commits(_ count: Int) -> String { "\(count) \(count == 1 ? "commit" : "commits")" }

    private func submit() {
        guard !isRunning else { return }
        (isRunning, errorMessage) = (true, nil)
        // The branch is the current one afterwards.
        let canChoose = choosesPlace
        Task {
            defer { isRunning = false }
            do {
                guard try await model.run(
                    request, overwrites: plan.isDiverged && overwrites, worktree: asWorktree ? path : nil,
                    localChanges: model.localChanges.isEmpty ? .doNothing : localChangesAction
                ) else { return }
                if canChoose {
                    model.uiState.checksOutPullRequestsInWorktree = asWorktree
                    model.persistUIState()
                }
                onDismiss()
            } catch {
                errorMessage = "\(error)"
            }
        }
    }
}
