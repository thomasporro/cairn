import Foundation
import Testing
@testable import GitCore

@Test func tagArgsMatchCSharpForLightweightAnnotatedAndDelete() {
    #expect(TagCommand.addLightweightArgs(name: "v1.0", basedOn: "abc123") == ["tag", "--no-sign", "v1.0", "abc123"])
    #expect(
        TagCommand.addAnnotatedArgs(name: "v1.0", basedOn: "abc123", messageFile: "/tmp/msg.txt", sign: false)
            == ["tag", "--no-sign", "-a", "v1.0", "abc123", "-F", "/tmp/msg.txt"]
    )
    #expect(
        TagCommand.addAnnotatedArgs(name: "v1.0", basedOn: "abc123", messageFile: nil, sign: true)
            == ["tag", "--sign", "-a", "v1.0", "abc123", "-m", "v1.0"]
    )
    #expect(TagCommand.deleteLocalArgs(name: "v1.0") == ["tag", "--delete", "v1.0"])
    #expect(TagCommand.pushArgs(remote: "origin", name: "v1.0") == ["push", "origin", "refs/tags/v1.0"])
    #expect(TagCommand.deleteRemoteArgs(remote: "origin", name: "v1.0") == ["push", "origin", "--delete", "refs/tags/v1.0"])
}

@Test func createPushListAndDeleteTagsIncludingRemote() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("sg-tags-\(UUID().uuidString)")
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

    try "hello\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "-A"], in: repo)
    _ = try await Git.run(["commit", "-m", "init"], in: repo)
    _ = try await Git.run(["push", "-u", "origin", "main"], in: repo)

    try await TagCommand.create(name: "v0.1", basedOn: "HEAD", annotated: false, message: "", in: repo)
    try await TagCommand.create(name: "v1.0", basedOn: "HEAD", annotated: true, message: "Release 1.0", in: repo)

    let tags = try await TagCommand.list(in: repo)
    #expect(tags.count == 2)
    let annotated = try #require(tags.first(where: { $0.name == "v1.0" }))
    #expect(annotated.isAnnotated == true)
    #expect(annotated.message == "Release 1.0")
    let lightweight = try #require(tags.first(where: { $0.name == "v0.1" }))
    #expect(lightweight.isAnnotated == false)

    // Push v1.0 to origin, then delete both locally and from origin
    try await TagCommand.push(name: "v1.0", to: "origin", in: repo)
    let remoteTagsBefore = try await Git.run(["ls-remote", "--tags", "origin"], in: repo)
    #expect(remoteTagsBefore.contains("refs/tags/v1.0"))

    try await TagCommand.delete(name: "v1.0", fromRemotes: ["origin"], in: repo)
    let remaining = try await TagCommand.list(in: repo)
    #expect(!remaining.contains(where: { $0.name == "v1.0" }))
    let remoteTagsAfter = try await Git.run(["ls-remote", "--tags", "origin"], in: repo)
    #expect(!remoteTagsAfter.contains("refs/tags/v1.0"))
}

@Test func annotatedTagsFollowTheSigningSetting() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-tag-sign-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }
    _ = try await Git.run(["init"], in: repo)
    // A key that can't exist, so a tag that tries to sign fails.
    for (key, value) in [("user.name", "Test"), ("user.email", "test@example.com"), ("commit.gpgsign", "false"),
                         ("gpg.format", "ssh"), ("user.signingkey", "/nonexistent/key"), ("tag.gpgsign", "true")] {
        try await GitConfig.set(key, value, scope: .local, in: repo)
    }
    _ = try await Git.run(["commit", "--allow-empty", "-m", "one"], in: repo)
    await #expect(throws: GitError.self) {
        try await TagCommand.create(name: "v1", basedOn: "HEAD", annotated: true, message: "one", in: repo)
    }
    try await TagCommand.create(name: "light", basedOn: "HEAD", annotated: false, message: "", in: repo)

    try await GitConfig.set("tag.gpgsign", "false", scope: .local, in: repo)
    try await TagCommand.create(name: "v1", basedOn: "HEAD", annotated: true, message: "one", in: repo)
    #expect(try await Git.run(["tag", "--list"], in: repo) == "light\nv1\n")
}
