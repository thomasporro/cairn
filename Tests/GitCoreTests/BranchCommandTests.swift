import Foundation
import Testing
@testable import GitCore

@Test func refNameValidationMatchesCSharpRules() {
    // Valid branch names
    #expect(RefName.isValidBranchName("main"))
    #expect(RefName.isValidBranchName("feature/login-flow"))
    #expect(RefName.isValidBranchName("release/1.2.0"))
    #expect(RefName.isValidBranchName("fix_issue_42"))

    // Invalid branch names
    #expect(!RefName.isValidBranchName(""))
    #expect(!RefName.isValidBranchName("HEAD"))
    #expect(!RefName.isValidBranchName("-leading-dash"))
    #expect(!RefName.isValidBranchName("@"))
    #expect(!RefName.isValidBranchName("/leading-slash"))
    #expect(!RefName.isValidBranchName("trailing-slash/"))
    #expect(!RefName.isValidBranchName("double//slash"))
    #expect(!RefName.isValidBranchName("trailing."))
    #expect(!RefName.isValidBranchName("two..dots"))
    #expect(!RefName.isValidBranchName("ref@{1}"))
    #expect(!RefName.isValidBranchName("has space"))
    #expect(!RefName.isValidBranchName("bad~1"))
    #expect(!RefName.isValidBranchName("bad^2"))
    #expect(!RefName.isValidBranchName("bad:name"))
    #expect(!RefName.isValidBranchName("bad?name"))
    #expect(!RefName.isValidBranchName("bad*name"))
    #expect(!RefName.isValidBranchName("bad[0]"))
    #expect(!RefName.isValidBranchName("bad\\slash"))
    #expect(!RefName.isValidBranchName("dir/.hidden"))
    #expect(!RefName.isValidBranchName("feature/file.lock"))
    #expect(!RefName.isValidBranchName("ctrl\u{07}char"))

    // Tags allow HEAD unlike branches
    #expect(RefName.isValidTagName("v1.0.0"))
    #expect(!RefName.isValidTagName("v1..0"))
}

@Test func branchCommandArgsMatchCSharp() {
    #expect(BranchCommand.createArgs(name: "feat", basedOn: "HEAD", force: false) == ["branch", "feat", "HEAD"])
    #expect(BranchCommand.createArgs(name: "feat", basedOn: "abc123", force: true) == ["branch", "-f", "feat", "abc123"])
    #expect(BranchCommand.renameArgs(from: "old", to: "new") == ["branch", "-M", "old", "new"])
    #expect(BranchCommand.setUpstreamArgs(branch: "main", tracking: "origin/main") == ["branch", "main", "-u", "origin/main"])
    #expect(BranchCommand.setUpstreamArgs(branch: "main", tracking: nil) == ["branch", "main", "--unset-upstream"])
    #expect(BranchCommand.deleteLocalArgs(name: "feat", force: false) == ["branch", "-d", "feat"])
    #expect(BranchCommand.deleteLocalArgs(name: "feat", force: true) == ["branch", "-D", "feat"])
}

@Test func createBranchFromCommitAndOptionallyCheckout() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("sg-branch-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }

    _ = try await Git.run(["init", "--initial-branch=main"], in: repo)
    _ = try await Git.run(["config", "user.name", "Tester"], in: repo)
    _ = try await Git.run(["config", "user.email", "t@example.com"], in: repo)

    try "a\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "first"], in: repo)
    let firstSHA = try await Git.run(["rev-parse", "HEAD"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)

    try "b\n".write(to: repo.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "second"], in: repo)

    // Create without checkout
    try await BranchCommand.create(name: "from-first", basedOn: firstSHA, checkout: false, allowOverwrite: false, in: repo)
    var branches = Branches.parse(try await Git.run(Branches.args, in: repo))
    #expect(branches.contains(where: { $0.name == "from-first" && !$0.isCurrent }))
    #expect(branches.first(where: \.isCurrent)?.name == "main")

    // Create with checkout
    try await BranchCommand.create(name: "feature/new", basedOn: "HEAD", checkout: true, allowOverwrite: false, in: repo)
    branches = Branches.parse(try await Git.run(Branches.args, in: repo))
    #expect(branches.first(where: \.isCurrent)?.name == "feature/new")
}

@Test func renameUnmergedForceDeleteAndMultiDeleteBranches() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("sg-branch-ops-\(UUID().uuidString)")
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

    try "v1\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "init"], in: repo)
    _ = try await Git.run(["push", "-u", "origin", "main"], in: repo)

    // Create unmerged branch with remote tracking
    _ = try await Git.run(["checkout", "-b", "old-name"], in: repo)
    try "unmerged\n".write(to: repo.appendingPathComponent("u.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "unmerged work"], in: repo)
    _ = try await Git.run(["push", "-u", "origin", "old-name"], in: repo)

    // Rename branch and add an unpushed commit so git treats it as unmerged
    try await BranchCommand.rename(from: "old-name", to: "renamed-topic", in: repo)
    try "unmerged-local\n".write(to: repo.appendingPathComponent("u2.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "unpushed local commit"], in: repo)
    _ = try await Git.run(["checkout", "main"], in: repo)

    // Two extra merged branches for multi-delete
    _ = try await Git.run(["branch", "temp-a"], in: repo)
    _ = try await Git.run(["branch", "temp-b"], in: repo)

    let allBranches = Branches.parse(try await Git.run(Branches.args, in: repo))
    let unmerged = try #require(allBranches.first(where: { $0.isLocal && $0.name == "renamed-topic" }))

    // Non-force delete fails with unmerged message
    do {
        try await BranchCommand.delete(branches: [unmerged], force: false, deleteUpstream: false, in: repo)
        Issue.record("Expected unmerged branch delete without force to fail")
    } catch {
        #expect(BranchCommand.isUnmergedDeleteError("\(error)"))
    }

    // Force delete + delete upstream removes both local and remote tracking branch
    try await BranchCommand.delete(branches: [unmerged], force: true, deleteUpstream: true, in: repo)
    let afterForce = Branches.parse(try await Git.run(Branches.args, in: repo))
    #expect(!afterForce.contains(where: { $0.isLocal && $0.name == "renamed-topic" }))
    #expect(!afterForce.contains(where: { $0.isRemote && $0.name == "origin/old-name" }))

    // Multi-delete temp-a and temp-b
    let toMultiDelete = afterForce.filter { $0.isLocal && ($0.name == "temp-a" || $0.name == "temp-b") }
    #expect(toMultiDelete.count == 2)
    try await BranchCommand.delete(branches: toMultiDelete, force: false, deleteUpstream: false, in: repo)
    let finalBranches = Branches.parse(try await Git.run(Branches.args, in: repo))
    #expect(!finalBranches.contains(where: { $0.name == "temp-a" || $0.name == "temp-b" }))
}

@Test func setAndUnsetUpstreamUpdatesBranchTrackBadge() async throws {
    let base = FileManager.default.temporaryDirectory
        .appendingPathComponent("sourcegit-upstream-\(UUID().uuidString)")
    let bare = base.appendingPathComponent("origin.git")
    let repo = base.appendingPathComponent("repo")
    try FileManager.default.createDirectory(at: bare, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: base) }

    _ = try await Git.run(["init", "--bare", "-b", "main"], in: bare)
    _ = try await Git.run(["init", "-b", "main"], in: repo)
    _ = try await Git.run(["config", "user.name", "Test User"], in: repo)
    _ = try await Git.run(["config", "user.email", "test@example.com"], in: repo)
    try "v1\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "initial"], in: repo)
    _ = try await Git.run(["remote", "add", "origin", bare.path], in: repo)
    _ = try await Git.run(["push", "-u", "origin", "main"], in: repo)

    // Create a local branch with 1 commit ahead of origin/main and no upstream
    _ = try await Git.run(["checkout", "-b", "topic"], in: repo)
    try "v2\n".write(to: repo.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "topic work"], in: repo)

    let before = Branches.parse(try await Git.run(Branches.args, in: repo))
    let topicBefore = try #require(before.first(where: { $0.isLocal && $0.name == "topic" }))
    #expect(topicBefore.upstream.isEmpty)
    #expect(topicBefore.ahead == 0)

    // Set upstream to origin/main -> ahead badge becomes 1
    try await BranchCommand.setUpstream(branch: "topic", tracking: "origin/main", in: repo)
    let afterSet = Branches.parse(try await Git.run(Branches.args, in: repo))
    let topicAfterSet = try #require(afterSet.first(where: { $0.isLocal && $0.name == "topic" }))
    #expect(topicAfterSet.upstream == "refs/remotes/origin/main")
    #expect(topicAfterSet.ahead == 1)

    // Unset upstream -> upstream and ahead badge clear
    try await BranchCommand.setUpstream(branch: "topic", tracking: nil, in: repo)
    let afterUnset = Branches.parse(try await Git.run(Branches.args, in: repo))
    let topicAfterUnset = try #require(afterUnset.first(where: { $0.isLocal && $0.name == "topic" }))
    #expect(topicAfterUnset.upstream.isEmpty)
    #expect(topicAfterUnset.ahead == 0)
}
