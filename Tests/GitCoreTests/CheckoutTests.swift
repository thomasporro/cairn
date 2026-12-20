import Foundation
import Testing
@testable import GitCore

@Test func checkoutArgsMatchCSharp() {
    #expect(CheckoutCommand.branchArgs(branch: "main", force: false) == ["checkout", "--progress", "main", "--"])
    #expect(CheckoutCommand.branchArgs(branch: "main", force: true) == ["checkout", "--progress", "--force", "main", "--"])
    #expect(
        CheckoutCommand.createBranchArgs(branch: "feat", basedOn: "refs/remotes/origin/feat", force: false, allowOverwrite: false)
            == ["checkout", "--progress", "-b", "feat", "refs/remotes/origin/feat", "--"]
    )
    #expect(
        CheckoutCommand.createBranchArgs(branch: "feat", basedOn: "HEAD", force: true, allowOverwrite: true)
            == ["checkout", "--progress", "--force", "-B", "feat", "HEAD", "--"]
    )
}

@Test func checkoutSwitchesLocalBranchWithStashAndDiscardAndTracksRemote() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("sg-checkout-\(UUID().uuidString)")
    let remote = base.appendingPathComponent("remote.git")
    let repo = base.appendingPathComponent("repo")
    try FileManager.default.createDirectory(at: remote, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: base) }

    _ = try await Git.run(["init", "--bare", "--initial-branch=main"], in: remote)
    _ = try await Git.run(["init", "--initial-branch=main"], in: repo)
    _ = try await Git.run(["config", "user.name", "Tester"], in: repo)
    _ = try await Git.run(["config", "user.email", "t@example.com"], in: repo)
    _ = try await Git.run(["remote", "add", "origin", remote.path], in: repo)

    let fileURL = repo.appendingPathComponent("a.txt")
    try "v1\n".write(to: fileURL, atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "init"], in: repo)
    _ = try await Git.run(["push", "-u", "origin", "main"], in: repo)

    _ = try await Git.run(["checkout", "-b", "topic"], in: repo)
    try "topic\n".write(to: fileURL, atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "topic work"], in: repo)
    _ = try await Git.run(["push", "-u", "origin", "topic"], in: repo)

    // Switch back to main cleanly
    try await CheckoutCommand.checkoutBranch("main", in: repo)
    let branches1 = Branches.parse(try await Git.run(Branches.args, in: repo))
    #expect(branches1.first(where: \.isCurrent)?.name == "main")

    // Modify file locally and checkout topic with stashAndReapply
    let otherURL = repo.appendingPathComponent("b.txt")
    try "staged-note\n".write(to: otherURL, atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "b.txt"], in: repo)
    try await CheckoutCommand.checkoutBranch("topic", localChangesAction: .stashAndReapply, in: repo)
    let branches2 = Branches.parse(try await Git.run(Branches.args, in: repo))
    #expect(branches2.first(where: \.isCurrent)?.name == "topic")
    #expect(FileManager.default.fileExists(atPath: otherURL.path))

    // Discard local changes on checkout back to main
    try "dirty\n".write(to: fileURL, atomically: true, encoding: .utf8)
    try await CheckoutCommand.checkoutBranch("main", localChangesAction: .discard, in: repo)
    #expect(try String(contentsOf: fileURL, encoding: .utf8) == "v1\n")

    // Delete local topic and recreate tracking branch from remote
    _ = try await Git.run(["branch", "-D", "topic"], in: repo)
    let remoteTopic = Branch(ref: "refs/remotes/origin/topic", name: "origin/topic", isRemote: true)
    try await CheckoutCommand.checkoutRemoteBranch(localName: "topic", remoteBranch: remoteTopic, in: repo)
    let branches3 = Branches.parse(try await Git.run(Branches.args, in: repo))
    let current = branches3.first(where: \.isCurrent)
    #expect(current?.name == "topic")
    #expect(current?.upstream == "refs/remotes/origin/topic")
}

@Test func detachedArgsIncludeForceWhenRequested() {
    #expect(CheckoutCommand.detachedArgs(revision: "abc1234", force: false) == ["checkout", "--detach", "--progress", "abc1234"])
    #expect(CheckoutCommand.detachedArgs(revision: "abc1234", force: true) == ["checkout", "--force", "--detach", "--progress", "abc1234"])
}

@Test func commitCheckoutResolverMatchesSourceGitRules() {
    let remoteMain = Branch(ref: "refs/remotes/origin/main", name: "origin/main", isRemote: true, head: "sha_remote_main")
    let localMainBehind = Branch(
        ref: "refs/heads/main",
        name: "main",
        isRemote: false,
        isCurrent: false,
        upstream: "refs/remotes/origin/main",
        ahead: 0,
        behind: 2,
        head: "sha_local_main"
    )
    let remoteFeature = Branch(ref: "refs/remotes/origin/feature", name: "origin/feature", isRemote: true, head: "sha_remote_feat")
    let localFeatureDiverged = Branch(
        ref: "refs/heads/feature",
        name: "feature",
        isRemote: false,
        isCurrent: false,
        upstream: "refs/remotes/origin/feature",
        ahead: 1,
        behind: 1,
        head: "sha_local_feat"
    )
    let remoteSynced = Branch(ref: "refs/remotes/origin/synced", name: "origin/synced", isRemote: true, head: "sha_synced")
    let localSynced = Branch(
        ref: "refs/heads/synced",
        name: "synced",
        isRemote: false,
        isCurrent: false,
        upstream: "refs/remotes/origin/synced",
        ahead: 0,
        behind: 0,
        head: "sha_synced"
    )
    let remoteUntracked = Branch(ref: "refs/remotes/origin/untracked", name: "origin/untracked", isRemote: true, head: "sha_untracked")
    let localCurrent = Branch(ref: "refs/heads/dev", name: "dev", isRemote: false, isCurrent: true, head: "sha_dev")

    let branches = [
        localCurrent,
        localMainBehind,
        remoteMain,
        localFeatureDiverged,
        remoteFeature,
        localSynced,
        remoteSynced,
        remoteUntracked,
    ]
    let classifier = CommitRefResolver(branches: branches, tags: [Tag(name: "v1.0", sha: "sha_plain")])
    let now = Date(timeIntervalSince1970: 1_700_000_000)

    // Remote branch resolution:
    // 1) Local tracking branch behind (ahead == 0) -> checkoutAndFastForward
    #expect(
        CommitCheckoutResolver.resolve(remoteBranch: remoteMain, branches: branches)
            == .checkoutAndFastForward(local: localMainBehind, remote: remoteMain)
    )
    // 2) Local tracking branch diverged (ahead > 0) -> createFromRemote
    #expect(
        CommitCheckoutResolver.resolve(remoteBranch: remoteFeature, branches: branches)
            == .createFromRemote(remoteFeature)
    )
    // 3) Local tracking branch up to date and not current -> checkoutLocal
    #expect(
        CommitCheckoutResolver.resolve(remoteBranch: remoteSynced, branches: branches)
            == .checkoutLocal(localSynced)
    )
    // 4) No local tracking branch -> createFromRemote
    #expect(
        CommitCheckoutResolver.resolve(remoteBranch: remoteUntracked, branches: branches)
            == .createFromRemote(remoteUntracked)
    )

    // Commit row double-click resolution:
    let headCommit = Commit(sha: "sha_dev", parents: [], refs: ["HEAD", "dev"], author: "A", email: "a@b", date: now, subject: "head", isCurrentHead: true)
    #expect(CommitCheckoutResolver.resolve(commit: headCommit, branches: branches, classifier: classifier) == .noAction)

    let remoteMainCommit = Commit(sha: "sha_remote_main", parents: [], refs: ["origin/main"], author: "A", email: "a@b", date: now, subject: "remote main")
    #expect(
        CommitCheckoutResolver.resolve(commit: remoteMainCommit, branches: branches, classifier: classifier)
            == .checkoutAndFastForward(local: localMainBehind, remote: remoteMain)
    )

    let localAndRemoteCommit = Commit(sha: "sha_synced", parents: [], refs: ["origin/synced", "synced"], author: "A", email: "a@b", date: now, subject: "synced")
    #expect(
        CommitCheckoutResolver.resolve(commit: localAndRemoteCommit, branches: branches, classifier: classifier)
            == .checkoutLocal(localSynced)
    )

    let untrackedRemoteCommit = Commit(sha: "sha_untracked", parents: [], refs: ["origin/untracked"], author: "A", email: "a@b", date: now, subject: "untracked")
    #expect(
        CommitCheckoutResolver.resolve(commit: untrackedRemoteCommit, branches: branches, classifier: classifier)
            == .createFromRemote(remoteUntracked)
    )

    let plainCommit = Commit(sha: "sha_plain", parents: [], refs: ["v1.0"], author: "A", email: "a@b", date: now, subject: "plain")
    #expect(
        CommitCheckoutResolver.resolve(commit: plainCommit, branches: branches, classifier: classifier)
            == .checkoutDetached(plainCommit)
    )

    // During bisect, always detached HEAD for non-HEAD commits:
    #expect(
        CommitCheckoutResolver.resolve(commit: remoteMainCommit, branches: branches, classifier: classifier, isBisecting: true)
            == .checkoutDetached(remoteMainCommit)
    )

    // Ref badge double-click resolution:
    let headBadge = CommitRefBadge(name: "dev", kind: .head)
    #expect(CommitCheckoutResolver.resolve(badge: headBadge, on: headCommit, branches: branches) == .noAction)

    let localBadge = CommitRefBadge(name: "synced", kind: .localBranch)
    #expect(CommitCheckoutResolver.resolve(badge: localBadge, on: localAndRemoteCommit, branches: branches) == .checkoutLocal(localSynced))

    let remoteBadge = CommitRefBadge(name: "origin/main", kind: .remoteBranch)
    #expect(
        CommitCheckoutResolver.resolve(badge: remoteBadge, on: remoteMainCommit, branches: branches)
            == .checkoutAndFastForward(local: localMainBehind, remote: remoteMain)
    )

    let tagBadge = CommitRefBadge(name: "v1.0", kind: .tag)
    #expect(CommitCheckoutResolver.resolve(badge: tagBadge, on: plainCommit, branches: branches) == nil)
}

@Test func checkoutAndFastForwardUpdatesLocalBranchAndPreservesUpstream() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("sg-checkout-ff-\(UUID().uuidString)")
    let remote = base.appendingPathComponent("remote.git")
    let repoA = base.appendingPathComponent("repoA")
    let repoB = base.appendingPathComponent("repoB")
    try FileManager.default.createDirectory(at: remote, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: repoA, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: base) }

    _ = try await Git.run(["init", "--bare", "--initial-branch=main"], in: remote)
    _ = try await Git.run(["init", "--initial-branch=main"], in: repoA)
    _ = try await Git.run(["config", "user.name", "Tester"], in: repoA)
    _ = try await Git.run(["config", "user.email", "t@example.com"], in: repoA)
    _ = try await Git.run(["remote", "add", "origin", remote.path], in: repoA)

    let fileA = repoA.appendingPathComponent("file.txt")
    try "v1\n".write(to: fileA, atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repoA)
    _ = try await Git.run(["commit", "-m", "init"], in: repoA)
    _ = try await Git.run(["push", "-u", "origin", "main"], in: repoA)

    // Clone into repoB and push a newer commit to origin/main
    _ = try await Git.run(["clone", remote.path, repoB.path], in: base)
    _ = try await Git.run(["config", "user.name", "Other"], in: repoB)
    _ = try await Git.run(["config", "user.email", "o@example.com"], in: repoB)
    let fileB = repoB.appendingPathComponent("file.txt")
    try "v2\n".write(to: fileB, atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repoB)
    _ = try await Git.run(["commit", "-m", "remote advance"], in: repoB)
    _ = try await Git.run(["push", "origin", "main"], in: repoB)

    // Create another local branch in repoA, fetch origin, and verify main is behind origin/main
    _ = try await Git.run(["checkout", "-b", "side"], in: repoA)
    _ = try await Git.run(["fetch", "origin"], in: repoA)
    let beforeBranches = Branches.parse(try await Git.run(Branches.args, in: repoA))
    let localMainBefore = try #require(beforeBranches.first(where: { $0.isLocal && $0.name == "main" }))
    let remoteMain = try #require(beforeBranches.first(where: { $0.isRemote && $0.name == "origin/main" }))
    #expect(localMainBefore.behind == 1)
    #expect(localMainBefore.ahead == 0)

    // Checkout and fast-forward main to origin/main with a staged change using stashAndReapply
    let noteURL = repoA.appendingPathComponent("note.txt")
    try "keep\n".write(to: noteURL, atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "note.txt"], in: repoA)

    try await CheckoutCommand.checkoutAndFastForward(
        localBranch: localMainBefore.name,
        target: remoteMain.head,
        localChangesAction: .stashAndReapply,
        in: repoA
    )

    let afterBranches = Branches.parse(try await Git.run(Branches.args, in: repoA))
    let localMainAfter = try #require(afterBranches.first(where: { $0.isLocal && $0.name == "main" }))
    #expect(localMainAfter.isCurrent)
    #expect(localMainAfter.head == remoteMain.head)
    #expect(localMainAfter.behind == 0)
    #expect(localMainAfter.upstream == "refs/remotes/origin/main")
    #expect(try String(contentsOf: fileA, encoding: .utf8) == "v2\n")
    #expect(FileManager.default.fileExists(atPath: noteURL.path))

    // Checkout detached with discard clears dirty working tree and detaches HEAD
    try "dirty\n".write(to: fileA, atomically: true, encoding: .utf8)
    try await CheckoutCommand.checkoutDetached(localMainBefore.head, localChangesAction: .discard, in: repoA)
    let headSHA = try await Git.run(["rev-parse", "HEAD"], in: repoA).trimmingCharacters(in: .whitespacesAndNewlines)
    #expect(headSHA == localMainBefore.head)
    #expect(try String(contentsOf: fileA, encoding: .utf8) == "v1\n")

    // Tag the detached commit and verify RepositorySnapshot populates headSHA and HeadSubtitle formats it
    _ = try await Git.run(["tag", "--no-sign", "0.0.1(261123011)", headSHA], in: repoA)
    let snapshot = try await RepositorySnapshot.load(in: repoA)
    #expect(snapshot.headSHA == headSHA)
    #expect(HeadSubtitle.format(currentBranch: nil, headSHA: snapshot.headSHA, tags: snapshot.tags) == "Detached · 0.0.1(261123011)")
}

@Test func headSubtitleFormatsBranchDetachedAndTags() {
    let sha = "abcdef1234567890abcdef1234567890abcdef12"
    let tag1 = Tag(name: "0.0.1(261123011)", sha: sha)
    let tag2 = Tag(name: "v0.0.1", sha: sha)
    let otherTag = Tag(name: "v0.0.0", sha: "1111111222222233333334444444555555566666")

    #expect(HeadSubtitle.format(currentBranch: "main", headSHA: sha, tags: [tag1]) == "main")
    #expect(HeadSubtitle.format(currentBranch: nil, headSHA: sha, tags: [otherTag]) == "Detached · abcdef1")
    #expect(HeadSubtitle.format(currentBranch: nil, headSHA: sha, tags: [tag1, otherTag]) == "Detached · 0.0.1(261123011)")
    #expect(HeadSubtitle.format(currentBranch: nil, headSHA: sha, tags: [tag1, tag2, otherTag]) == "Detached · 0.0.1(261123011) (+1)")
    #expect(HeadSubtitle.format(currentBranch: nil, headSHA: "0000000000000000000000000000000000000000", tags: [tag1]) == "")
    #expect(HeadSubtitle.format(currentBranch: nil, headSHA: nil, tags: [tag1]) == "")
}

@Test func checkoutErrorFormatterExplainsCauseAndConfirmsHeadStayedPut() {
    let home = "/Users/tester"

    // Pre-detected worktree conflict
    let occupied = CheckoutErrorFormatter.worktreeOccupied(
        branchName: "feature/auth",
        worktreePath: "/Users/tester/code/cairn-auth",
        currentBranch: "main",
        homeDirectory: home
    )
    #expect(occupied.title == "Unable to Checkout “feature/auth”")
    #expect(occupied.message == "Already checked out in worktree ~/code/cairn-auth. You are still on main.")
    #expect(occupied.details == nil)

    // Git stderr worktree conflict (newer Git wording)
    let worktreeStderr = "fatal: 'feature/auth' is already used by worktree at '/Users/tester/code/cairn-auth'"
    let parsedWorktree = CheckoutErrorFormatter.format(
        branchName: "feature/auth",
        currentBranch: "main",
        rawError: worktreeStderr,
        homeDirectory: home
    )
    #expect(parsedWorktree.title == "Unable to Checkout “feature/auth”")
    #expect(parsedWorktree.message == "Already checked out in worktree ~/code/cairn-auth. You are still on main.")
    #expect(parsedWorktree.details == worktreeStderr)

    // Untracked files overwrite while detached
    let untrackedStderr = """
    error: The following untracked working tree files would be overwritten by checkout:
    \tREADME.md
    Please move or remove them before you switch branches.
    """
    let untracked = CheckoutErrorFormatter.format(
        branchName: "release/1.0",
        currentBranch: nil,
        rawError: untrackedStderr,
        homeDirectory: home
    )
    #expect(untracked.title == "Unable to Checkout “release/1.0”")
    #expect(untracked.message == "Untracked files would be overwritten. Move or remove them, then try again. HEAD was not moved.")
    #expect(untracked.details == untrackedStderr)

    // Local changes overwrite
    let localChangesStderr = "error: Your local changes to the following files would be overwritten by checkout:\n\tPackage.swift"
    let localChanges = CheckoutErrorFormatter.format(
        branchName: "develop",
        currentBranch: "main",
        rawError: localChangesStderr,
        homeDirectory: home
    )
    #expect(localChanges.message == "Local changes would be overwritten. Commit, stash, or discard them, then try again. You are still on main.")

    // Repository lock
    let lockStderr = "fatal: Unable to create '/tmp/repo/.git/index.lock': File exists."
    let lock = CheckoutErrorFormatter.format(
        branchName: "develop",
        currentBranch: "main",
        rawError: lockStderr,
        homeDirectory: home
    )
    #expect(lock.message == "Another Git process is using this repository. Wait for it to finish, then try again. You are still on main.")

    // Generic fallback
    let generic = CheckoutErrorFormatter.format(
        branchName: "ghost",
        currentBranch: "main",
        rawError: "error: pathspec 'ghost' did not match any file(s) known to git",
        homeDirectory: home
    )
    #expect(generic.message == "Pathspec 'ghost' did not match any file(s) known to git. You are still on main.")
}

/// Only untracked files means nothing gets stashed; the user's older stash must stay untouched.
@Test func autoStashLeavesOlderStashesAlone() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("autostash-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }
    func write(_ name: String, _ text: String) throws {
        try Data(text.utf8).write(to: repo.appendingPathComponent(name))
    }
    func git(_ args: String...) async throws -> String { try await Git.run(args, in: repo) }
    _ = try await git("init", "-q", "-b", "main")
    _ = try await git("config", "user.name", "T")
    _ = try await git("config", "user.email", "t@example.com")
    // The branch shares its name with a tracked file, which plain `git checkout topic` refuses.
    try write("topic", "base")
    _ = try await git("add", "-A")
    _ = try await git("commit", "-qm", "c")
    _ = try await git("branch", "topic")
    try write("topic", "mine")
    _ = try await git("stash", "push", "-m", "keep me")

    try write("new.txt", "x")
    try await CheckoutCommand.checkoutBranch("topic", localChangesAction: .stashAndReapply, in: repo)
    #expect(try await git("stash", "list").contains("keep me"))

    try write("topic", "staged")
    _ = try await git("add", "topic")
    try await CheckoutCommand.checkoutBranch("main", localChangesAction: .stashAndReapply, in: repo)
    #expect(try await git("status", "--porcelain", "-uno") == "M  topic\n")
    await #expect(throws: (any Error).self) {
        try await CheckoutCommand.checkoutBranch("missing", localChangesAction: .stashAndReapply, in: repo)
    }
    #expect(try await git("status", "--porcelain", "-uno") == "M  topic\n")
    #expect(try await git("stash", "list").split(separator: "\n").count == 1)
}

@Test func countsCommitsOnlyADetachedHeadHolds() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-unreachable-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }
    func commit(_ message: String) async throws {
        _ = try await Git.run(["-c", "user.name=T", "-c", "user.email=t@example.local", "-c", "commit.gpgsign=false", "commit", "--allow-empty", "-m", message], in: repo)
    }
    _ = try await Git.run(["init", "-b", "main"], in: repo)
    try await commit("one")
    #expect(try await UnreachableCommits.count(leavingFor: "refs/heads/main", in: repo) == 0)
    _ = try await Git.run(["checkout", "--detach"], in: repo)
    #expect(try await UnreachableCommits.count(leavingFor: "refs/heads/main", in: repo) == 0)
    try await commit("two")
    try await commit("three")
    #expect(try await UnreachableCommits.count(leavingFor: "refs/heads/main", in: repo) == 2)
    // A new branch that starts here keeps them.
    let head = try await Git.run(["rev-parse", "HEAD"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)
    #expect(try await UnreachableCommits.count(leavingFor: head, in: repo) == 0)
    _ = try await Git.run(["tag", "keep"], in: repo)
    #expect(try await UnreachableCommits.count(leavingFor: "refs/heads/main", in: repo) == 0)
}

@Test func overwritingALocalBranchCountsWhatOnlyItHolds() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-overwrite-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    _ = try await Git.run(["init", "--bare", "-b", "main", "remote.git"], in: root)
    _ = try await Git.run(["clone", "remote.git", "repo"], in: root)
    let repo = root.appendingPathComponent("repo")
    for (key, value) in [("user.name", "Test"), ("user.email", "test@example.com"), ("commit.gpgsign", "false")] {
        try await GitConfig.set(key, value, scope: .local, in: repo)
    }
    func commit(_ message: String) async throws {
        _ = try await Git.run(["commit", "--allow-empty", "-m", message], in: repo)
    }
    _ = try await Git.run(["checkout", "-B", "fix/login"], in: repo)
    try await commit("pushed")
    _ = try await Git.run(["push", "origin", "fix/login"], in: repo)
    let remote = Branch(ref: "refs/remotes/origin/fix/login", name: "origin/fix/login", isRemote: true, isCurrent: false)
    func lost() async throws -> Int {
        try await UnreachableCommits.count(overwriting: "fix/login", with: remote.ref, in: repo)
    }
    #expect(try await lost() == 0)

    try await commit("tagged")
    _ = try await Git.run(["tag", "v1"], in: repo)
    try await commit("on another branch")
    // A name that starts the same must not be left out with it.
    _ = try await Git.run(["branch", "fix/login-2"], in: repo)
    #expect(try await lost() == 0)
    try await commit("only here 1")
    try await commit("only here 2")
    #expect(try await lost() == 2)

    // Refused unless asked for.
    await #expect(throws: GitError.self) {
        try await CheckoutCommand.checkoutRemoteBranch(localName: "fix/login", remoteBranch: remote, in: repo)
    }
    #expect(try await lost() == 2)

    // Also while it is the current branch, and with changes that come along.
    try Data("draft\n".utf8).write(to: repo.appendingPathComponent("draft.txt"))
    try await CheckoutCommand.checkoutRemoteBranch(
        localName: "fix/login", remoteBranch: remote, localChangesAction: .stashAndReapply, allowOverwrite: true, in: repo
    )
    #expect(try await Git.run(["log", "--format=%s", "fix/login"], in: repo) == "pushed\n")
    #expect(try await Git.run(["rev-parse", "--abbrev-ref", "HEAD@{upstream}"], in: repo) == "origin/fix/login\n")
    #expect(FileManager.default.fileExists(atPath: repo.appendingPathComponent("draft.txt").path))
}

@Test func checkoutWithStashReportsConflictWhenReapplyingFails() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("sg-checkout-conflict-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }

    _ = try await Git.run(["init", "--initial-branch=main"], in: repo)
    _ = try await Git.run(["config", "user.name", "Tester"], in: repo)
    _ = try await Git.run(["config", "user.email", "t@example.com"], in: repo)
    let fileURL = repo.appendingPathComponent("a.txt")
    try "v1\n".write(to: fileURL, atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "init"], in: repo)
    _ = try await Git.run(["checkout", "-b", "topic"], in: repo)
    try "topic\n".write(to: fileURL, atomically: true, encoding: .utf8)
    _ = try await Git.run(["commit", "-am", "topic work"], in: repo)
    _ = try await Git.run(["checkout", "main"], in: repo)

    try "mine\n".write(to: fileURL, atomically: true, encoding: .utf8)
    await #expect(throws: AutoStashConflict.self) {
        try await CheckoutCommand.checkoutBranch("topic", localChangesAction: .stashAndReapply, in: repo)
    }
    let branches = Branches.parse(try await Git.run(Branches.args, in: repo))
    #expect(branches.first(where: \.isCurrent)?.name == "topic")
    #expect(try await Git.run(["stash", "list"], in: repo).contains("CHECKOUT_AUTO_STASH"))
}
