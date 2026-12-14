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
