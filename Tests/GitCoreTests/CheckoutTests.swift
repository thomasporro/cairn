import Foundation
import Testing
@testable import GitCore

@Test func checkoutArgsMatchCSharp() {
    #expect(CheckoutCommand.branchArgs(branch: "main", force: false) == ["checkout", "--progress", "main"])
    #expect(CheckoutCommand.branchArgs(branch: "main", force: true) == ["checkout", "--progress", "--force", "main"])
    #expect(
        CheckoutCommand.createBranchArgs(branch: "feat", basedOn: "refs/remotes/origin/feat", force: false, allowOverwrite: false)
            == ["checkout", "--progress", "-b", "feat", "refs/remotes/origin/feat"]
    )
    #expect(
        CheckoutCommand.createBranchArgs(branch: "feat", basedOn: "HEAD", force: true, allowOverwrite: true)
            == ["checkout", "--progress", "--force", "-B", "feat", "HEAD"]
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
