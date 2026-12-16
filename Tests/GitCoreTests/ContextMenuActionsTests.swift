import Foundation
import Testing
@testable import GitCore

@Test func remoteVisitAndPullRequestURLsMatchCSharp() {
    let ghSSH = Remote(name: "origin", url: "git@github.com:sourcegit-org/sourcegit.git")
    #expect(ghSSH.visitURL?.absoluteString == "https://github.com/sourcegit-org/sourcegit")
    #expect(ghSSH.createPullRequestURL(branch: "feat/m6")?.absoluteString == "https://github.com/sourcegit-org/sourcegit/compare/feat/m6?expand=1")

    let glHTTPS = Remote(name: "origin", url: "https://gitlab.com/group/project.git")
    #expect(glHTTPS.visitURL?.absoluteString == "https://gitlab.com/group/project")
    #expect(glHTTPS.createPullRequestURL(branch: "fix/bug")?.absoluteString == "https://gitlab.com/group/project/-/merge_requests/new?merge_request%5Bsource_branch%5D=fix/bug")

    let bbSSH = Remote(name: "origin", url: "git@ssh.bitbucket.org:team/repo.git")
    #expect(bbSSH.visitURL?.absoluteString == "https://bitbucket.org/team/repo")
    #expect(bbSSH.createPullRequestURL(branch: "dev")?.absoluteString == "https://bitbucket.org/team/repo/pull-requests/new?source=dev")

    let local = Remote(name: "local", url: "/tmp/some-bare.git")
    #expect(local.visitURL == nil)
    #expect(local.createPullRequestURL(branch: "main") == nil)
}

@Test func checkoutDetachedAndFileArgsMatchCSharp() {
    #expect(CheckoutCommand.detachedArgs(revision: "abc1234") == ["checkout", "--detach", "--progress", "abc1234"])
    #expect(CheckoutCommand.fileArgs(revision: "abc1234", path: "README.md") == ["--literal-pathspecs", "checkout", "--no-overlay", "abc1234", "--", "README.md"])
}

@Test func checkoutDetachedAndCheckoutFileWorkInGitRepo() async throws {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("Cairn-context-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    _ = try await Git.run(["init", "-b", "main"], in: dir)
    _ = try await Git.run(["config", "user.name", "Test User"], in: dir)
    _ = try await Git.run(["config", "user.email", "test@example.com"], in: dir)

    let fileURL = dir.appendingPathComponent("note.txt")
    try "v1\n".write(to: fileURL, atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "note.txt"], in: dir)
    _ = try await Git.run(["commit", "-m", "Initial"], in: dir)
    let firstSHA = try await Git.run(["rev-parse", "HEAD"], in: dir).trimmingCharacters(in: .whitespacesAndNewlines)

    try "v2\n".write(to: fileURL, atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "note.txt"], in: dir)
    _ = try await Git.run(["commit", "-m", "Second"], in: dir)

    try await CheckoutCommand.checkoutFile("note.txt", at: firstSHA, in: dir)
    let restored = try String(contentsOf: fileURL, encoding: .utf8)
    #expect(restored == "v1\n")

    _ = try await Git.run(["checkout", "--", "note.txt"], in: dir)
    try await CheckoutCommand.checkoutDetached(firstSHA, in: dir)
    let head = try await Git.run(["rev-parse", "HEAD"], in: dir).trimmingCharacters(in: .whitespacesAndNewlines)
    #expect(head == firstSHA)
}
