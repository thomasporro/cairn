import GitCore
import SwiftUI

/// Single mutually-exclusive sheet router for repository actions.
enum RepoSheet: Identifiable {
    case fetch
    case pull
    case push
    /// Push with another local branch than the current one as the source.
    case pushBranch(Branch)
    case addRemote
    case editRemote(Remote)
    case deleteRemote(Remote)
    case checkout(Branch)
    case checkoutAndFastForward(local: Branch, remote: Branch)
    case checkoutDetached(Commit)
    case createBranch(BranchBase)
    case renameBranch(Branch)
    case setUpstream(Branch)
    case deleteBranches(DeleteBranchesRequest)
    case createTag(Commit)
    case pushTag(Tag)
    case deleteTag(Tag)
    case merge(Branch)
    case mergeTag(Tag)
    case mergeCommits([Commit])
    case stash([LocalChange]?)
    case applyStash(Stash)
    case branchFromStash(Stash)
    case dropStash(Stash)
    case clearStashes
    case cherryPick([Commit])
    case revert(Commit)
    case reset(Commit, initialMode: ResetMode = .mixed)
    case rebase(RebaseTarget)
    /// `preset` sets the action of single commits (the commit menu's Reword, Squash into Parent, Fixup, Drop).
    case interactiveRebase(Commit, squashing: Set<String> = [], preset: [String: InteractiveRebaseAction] = [:])
    case discard([LocalChange])
    case resolveConflicts(LocalChange, previewResolutions: [ConflictResolution?] = [])
    case blame(path: String, revision: String)
    case fileHistory(path: String, isDirectory: Bool)
    case compare(start: String, end: String)
    case addSubmodule
    case removeSubmodule(Submodule)
    case addWorktree
    case addWorktreeFor(Branch)
    case commandLog
    case cleanup
    case removeWorktree(Worktree)
    case addToIgnore(pattern: String)
    case assumeUnchanged
    case applyPatch
    case archive(revision: String, label: String)
    case lfsTrack(pattern: String)
    case lfsLocks(previewLocks: [LFSLock]?)
    case gitFlowInit
    case gitFlowStart(GitFlowBranchType)
    case gitFlowFinish(Branch, GitFlowBranchType)
    case customActions
    case executeCustomAction(CustomAction, CustomActionContext)
    case conventionalCommit
    case reflog
    case recoverLostWork(selected: String?)
    case editPullRequest(PullRequestPageModel, PullRequest)
    case mergePullRequest(PullRequestPageModel, PullRequest)
    case checkOutPullRequest(PullRequestCheckoutRequest)
    case createPullRequest(NewPullRequestModel)

    var id: String {
        switch self {
        case .fetch: "fetch"
        case .pull: "pull"
        case .push: "push"
        case .pushBranch(let b): "push:\(b.id)"
        case .addRemote: "addRemote"
        case .editRemote(let r): "editRemote:\(r.id)"
        case .deleteRemote(let r): "deleteRemote:\(r.id)"
        case .checkout(let b): "checkout:\(b.id)"
        case .checkoutAndFastForward(let local, let remote): "checkoutFF:\(local.id):\(remote.id)"
        case .checkoutDetached(let c): "checkoutDetached:\(c.id)"
        case .createBranch(let base): "createBranch:\(base.id)"
        case .renameBranch(let b): "renameBranch:\(b.id)"
        case .setUpstream(let b): "setUpstream:\(b.id)"
        case .deleteBranches(let req): "deleteBranches:\(req.id)"
        case .createTag(let c): "createTag:\(c.id)"
        case .pushTag(let t): "pushTag:\(t.id)"
        case .deleteTag(let t): "deleteTag:\(t.id)"
        case .merge(let b): "merge:\(b.id)"
        case .mergeTag(let t): "mergeTag:\(t.id)"
        case .mergeCommits(let cs): "mergeCommits:\(cs.map(\.id).joined(separator: ","))"
        case .stash(let changes): "stash:\(changes?.map(\.id).joined(separator: ",") ?? "all")"
        case .applyStash(let s): "applyStash:\(s.id)"
        case .branchFromStash(let s): "branchFromStash:\(s.id)"
        case .dropStash(let s): "dropStash:\(s.id)"
        case .clearStashes: "clearStashes"
        case .cherryPick(let cs): "cherryPick:\(cs.map(\.id).joined(separator: ","))"
        case .revert(let c): "revert:\(c.id)"
        case .reset(let c, let mode): "reset:\(c.id):\(mode.rawValue)"
        case .rebase(let target): "rebase:\(target.id)"
        case .interactiveRebase(let commit, let squashing, let preset):
            "interactiveRebase:\(commit.id):\(squashing.count):\(preset.map { "\($0.key)=\($0.value.rawValue)" }.sorted().joined(separator: ","))"
        case .discard(let changes): "discard:\(changes.map(\.id).joined(separator: ","))"
        case .resolveConflicts(let change, _): "resolveConflicts:\(change.path)"
        case .blame(let path, let revision): "blame:\(revision):\(path)"
        case .compare(let start, let end): "compare:\(start):\(end)"
        case .addSubmodule: "addSubmodule"
        case .removeSubmodule(let submodule): "removeSubmodule:\(submodule.path)"
        case .addWorktree: "addWorktree"
        case .addWorktreeFor(let b): "addWorktree:\(b.id)"
        case .commandLog: "commandLog"
        case .cleanup: "cleanup"
        case .removeWorktree(let worktree): "removeWorktree:\(worktree.path)"
        case .addToIgnore(let pattern): "addToIgnore:\(pattern)"
        case .assumeUnchanged: "assumeUnchanged"
        case .applyPatch: "applyPatch"
        case .archive(let rev, _): "archive:\(rev)"
        case .lfsTrack(let p): "lfsTrack:\(p)"
        case .lfsLocks: "lfsLocks"
        case .gitFlowInit: "gitFlowInit"
        case .gitFlowStart(let type): "gitFlowStart:\(type.rawValue)"
        case .gitFlowFinish(let b, let type): "gitFlowFinish:\(type.rawValue):\(b.id)"
        case .customActions: "customActions"
        case .executeCustomAction(let action, _): "executeCustomAction:\(action.id.uuidString)"
        case .conventionalCommit: "conventionalCommit"
        case .reflog: "reflog"
        case .editPullRequest(let page, _): "editPullRequest:\(page.number)"
        case .mergePullRequest(let page, _): "mergePullRequest:\(page.number)"
        case .createPullRequest(let new): "createPullRequest:\(new.route.remote)/\(new.route.branch)"
        case .checkOutPullRequest(let request): "checkOutPullRequest:\(request.item.number)"
        case .recoverLostWork(let selected): "recoverLostWork:\(selected ?? "")"
        case .fileHistory(let path, let isDirectory): "fileHistory:\(isDirectory):\(path)"
        }
    }
}

struct RepoSheetContent: View {
    let sheet: RepoSheet
    @Bindable var model: RepoModel

    private func dismiss() {
        model.activeSheet = nil
    }

    var body: some View {
        switch sheet {
        case .editPullRequest(let page, let pullRequest):
            EditPullRequestSheet(page: page, pullRequest: pullRequest, model: model, onDismiss: dismiss)
        case .mergePullRequest(let page, let pullRequest):
            MergePullRequestSheet(page: page, item: pullRequest, model: model, onDismiss: dismiss)
        case .checkOutPullRequest(let request):
            CheckoutPullRequestSheet(request: request, model: model, onDismiss: dismiss)
        case .createPullRequest(let new):
            CreatePullRequestSheet(new: new, model: model, onDismiss: dismiss)
        case .fetch:
            FetchSheet(model: model, onDismiss: dismiss)
        case .pull:
            PullSheet(model: model, onDismiss: dismiss)
        case .push:
            PushSheet(
                model: model,
                onDismiss: dismiss,
                onSwitchToPull: { model.activeSheet = .pull }
            )
        case .pushBranch(let branch):
            PushSheet(
                model: model,
                onDismiss: dismiss,
                onSwitchToPull: { model.activeSheet = .pull },
                initialBranch: branch.name
            )
        case .addRemote:
            AddRemoteSheet(model: model, onDismiss: dismiss)
        case .editRemote(let remote):
            EditRemoteSheet(model: model, remote: remote, onDismiss: dismiss)
        case .deleteRemote(let remote):
            DeleteRemoteSheet(model: model, remote: remote, onDismiss: dismiss)
        case .checkout(let branch):
            CheckoutSheet(model: model, branch: branch, onDismiss: dismiss)
        case .checkoutAndFastForward(let local, let remote):
            CheckoutAndFastForwardSheet(model: model, localBranch: local, remoteBranch: remote, onDismiss: dismiss)
        case .checkoutDetached(let commit):
            CheckoutDetachedSheet(model: model, commit: commit, onDismiss: dismiss)
        case .createBranch(let base):
            CreateBranchSheet(model: model, base: base, onDismiss: dismiss)
        case .renameBranch(let branch):
            RenameBranchSheet(model: model, branch: branch, onDismiss: dismiss)
        case .setUpstream(let branch):
            SetUpstreamSheet(model: model, localBranch: branch, onDismiss: dismiss)
        case .deleteBranches(let request):
            DeleteBranchesSheet(model: model, request: request, onDismiss: dismiss)
        case .createTag(let commit):
            CreateTagSheet(model: model, commit: commit, onDismiss: dismiss)
        case .pushTag(let tag):
            PushTagSheet(model: model, tag: tag, onDismiss: dismiss)
        case .deleteTag(let tag):
            DeleteTagSheet(model: model, tag: tag, onDismiss: dismiss)
        case .merge(let branch):
            MergeSheet(model: model, sourceBranch: branch, onDismiss: dismiss)
        case .mergeTag(let tag):
            MergeSheet(
                model: model, sourceBranch: Branch(ref: "refs/tags/\(tag.name)", name: tag.name, isRemote: false),
                onDismiss: dismiss, isTag: true
            )
        case .mergeCommits(let commits):
            MergeCommitsSheet(model: model, commits: commits, onDismiss: dismiss)
        case .stash(let changes):
            StashSheet(model: model, selectedChanges: changes, onDismiss: dismiss)
        case .applyStash(let stash):
            ApplyStashSheet(model: model, stash: stash, onDismiss: dismiss)
        case .branchFromStash(let stash):
            BranchFromStashSheet(model: model, stash: stash, onDismiss: dismiss)
        case .dropStash(let stash):
            DropStashSheet(model: model, stash: stash, onDismiss: dismiss)
        case .clearStashes:
            ClearStashesSheet(model: model, onDismiss: dismiss)
        case .cherryPick(let commits):
            CherryPickSheet(model: model, commits: commits, onDismiss: dismiss)
        case .revert(let commit):
            RevertSheet(model: model, commit: commit, onDismiss: dismiss)
        case .reset(let commit, let mode):
            ResetSheet(model: model, targetCommit: commit, initialMode: mode, onDismiss: dismiss)
        case .rebase(let target):
            RebaseSheet(model: model, target: target, onDismiss: dismiss)
        case .interactiveRebase(let commit, let squashing, let preset):
            InteractiveRebaseSheet(model: model, baseCommit: commit, squashing: squashing, preset: preset, onDismiss: dismiss)
        case .compare(let start, let end):
            CompareSheet(model: model, start: start, end: end, onDismiss: dismiss)
        case .addSubmodule:
            AddSubmoduleSheet(model: model, onDismiss: dismiss)
        case .removeSubmodule(let submodule):
            RemoveSubmoduleSheet(model: model, submodule: submodule, onDismiss: dismiss)
        case .addWorktree:
            AddWorktreeSheet(model: model, onDismiss: dismiss)
        case .addWorktreeFor(let branch):
            AddWorktreeSheet(model: model, onDismiss: dismiss, preset: branch)
        case .commandLog:
            CommandLogSheet(model: model, onDismiss: dismiss)
        case .cleanup:
            CleanupSheet(model: model, onDismiss: dismiss)
        case .removeWorktree(let worktree):
            RemoveWorktreeSheet(model: model, worktree: worktree, onDismiss: dismiss)
        case .addToIgnore(let pattern):
            AddToIgnoreSheet(model: model, initialPattern: pattern, onDismiss: dismiss)
        case .assumeUnchanged:
            AssumeUnchangedSheet(model: model, onDismiss: dismiss)
        case .applyPatch:
            ApplyPatchSheet(model: model, onDismiss: dismiss)
        case .archive(let revision, let label):
            ArchiveSheet(model: model, revision: revision, label: label, onDismiss: dismiss)
        case .lfsTrack(let pattern):
            LFSTrackSheet(model: model, initialPattern: pattern, onDismiss: dismiss)
        case .lfsLocks(let previewLocks):
            LFSLocksSheet(model: model, previewLocks: previewLocks, onDismiss: dismiss)
        case .gitFlowInit:
            GitFlowInitSheet(model: model, onDismiss: dismiss)
        case .gitFlowStart(let type):
            GitFlowStartSheet(model: model, type: type, onDismiss: dismiss)
        case .gitFlowFinish(let branch, let type):
            GitFlowFinishSheet(model: model, branch: branch, type: type, onDismiss: dismiss)
        case .customActions:
            CustomActionsSheet(model: model, onDismiss: dismiss)
        case .executeCustomAction(let action, let context):
            ExecuteCustomActionSheet(model: model, action: action, context: context, onDismiss: dismiss)
        case .conventionalCommit:
            ConventionalCommitSheet(model: model, onDismiss: dismiss)
        case .reflog:
            ReflogSheet(model: model, onDismiss: dismiss)
        case .recoverLostWork(let selected):
            RecoverySheet(model: model, initialSelection: selected, onDismiss: dismiss)
        case .fileHistory(let path, let isDirectory):
            FileHistorySheet(model: model, path: path, isDirectory: isDirectory, onDismiss: dismiss)
        case .resolveConflicts(let change, let previewResolutions):
            ConflictEditorSheet(model: model, change: change, previewResolutions: previewResolutions, onDismiss: dismiss)
        case .blame(let path, let revision):
            BlameSheet(model: model, path: path, revision: revision, onDismiss: dismiss)
        case .discard(let changes):
            DiscardSheet(
                changes: changes,
                onDiscard: {
                    model.activeSheet = nil
                    Task { await model.discard(changes) }
                },
                onCancel: dismiss
            )
        }
    }
}
