import Foundation
import Testing
@testable import GitCore

@Test func remoteURLValidationAcceptsHttpsSshScpGitAndLocalPaths() throws {
    // HTTPS / HTTP
    #expect(RemoteCommand.isValidURL("https://github.com/sourcegit-scm/sourcegit.git"))
    #expect(RemoteCommand.isValidURL("https://github.com/org/repo"))
    #expect(RemoteCommand.isValidURL("http://git.example.com:8080/team/app.git"))

    // git://
    #expect(RemoteCommand.isValidURL("git://github.com/org/repo.git"))

    // SSH URL
    #expect(RemoteCommand.isValidURL("ssh://git@github.com/org/repo.git"))
    #expect(RemoteCommand.isValidURL("ssh://git@gitlab.example.com:2222/team/sub/repo.git"))
    #expect(RemoteCommand.isSSH("ssh://git@github.com/org/repo.git"))

    // SCP-style SSH
    #expect(RemoteCommand.isValidURL("git@github.com:sourcegit-scm/sourcegit.git"))
    #expect(RemoteCommand.isValidURL("git@gitlab.example.com:2222:group/repo"))
    #expect(RemoteCommand.isSSH("git@github.com:sourcegit-scm/sourcegit.git"))

    // Local & file://
    #expect(RemoteCommand.isValidURL("file:///tmp/bare.git"))
    #expect(RemoteCommand.isValidURL("../bare.git"))

    // Reject invalid URLs
    #expect(!RemoteCommand.isValidURL(""))
    #expect(!RemoteCommand.isValidURL("not-a-url"))
    #expect(!RemoteCommand.isValidURL("https://github.com/"))
    #expect(!RemoteCommand.isValidURL("https://github.com/org/repo/"))
    #expect(!RemoteCommand.isValidURL("ftp://example.com/repo.git"))

    // Remote name validation
    #expect(RemoteCommand.isValidName("origin"))
    #expect(RemoteCommand.isValidName("upstream-2.0"))
    #expect(!RemoteCommand.isValidName(""))
    #expect(!RemoteCommand.isValidName("bad name"))
    #expect(!RemoteCommand.isValidName("bad/name"))
}

@Test func remoteCommandArgsMatchCSharp() {
    #expect(RemoteCommand.addArgs(name: "upstream", url: "https://example.com/repo.git") == [
        "remote", "add", "upstream", "https://example.com/repo.git",
    ])
    #expect(RemoteCommand.deleteArgs(name: "upstream") == ["remote", "remove", "upstream"])
    #expect(RemoteCommand.renameArgs(from: "origin", to: "upstream") == ["remote", "rename", "origin", "upstream"])
    #expect(RemoteCommand.pruneArgs(name: "origin") == ["remote", "prune", "origin"])
    #expect(RemoteCommand.setURLArgs(name: "origin", url: "git@example.com:a/b.git") == [
        "remote", "set-url", "origin", "git@example.com:a/b.git",
    ])
    #expect(RemoteCommand.setURLArgs(name: "origin", url: "https://old.example/a.git", isDelete: true, isPush: true) == [
        "remote", "set-url", "--delete", "--push", "origin", "https://old.example/a.git",
    ])
}

@Test func addEditPruneAndDeleteRemoteInGitRepo() async throws {
    let base = FileManager.default.temporaryDirectory
        .appendingPathComponent("sourcegit-remote-\(UUID().uuidString)")
    let bareURL = base.appendingPathComponent("upstream.git")
    let seedURL = base.appendingPathComponent("seed")
    let localURL = base.appendingPathComponent("local")
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: base) }

    // Create a bare remote with two branches (main + stale)
    try FileManager.default.createDirectory(at: bareURL, withIntermediateDirectories: true)
    _ = try await Git.run(["init", "--bare", "-b", "main"], in: bareURL)

    try FileManager.default.createDirectory(at: seedURL, withIntermediateDirectories: true)
    _ = try await Git.run(["init", "-b", "main"], in: seedURL)
    _ = try await Git.run(["config", "user.name", "Test User"], in: seedURL)
    _ = try await Git.run(["config", "user.email", "test@example.com"], in: seedURL)
    try "hello\n".write(to: seedURL.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "README.md"], in: seedURL)
    _ = try await Git.run(["commit", "-m", "Initial"], in: seedURL)
    _ = try await Git.run(["remote", "add", "origin", bareURL.path], in: seedURL)
    _ = try await Git.run(["push", "-u", "origin", "main"], in: seedURL)
    _ = try await Git.run(["checkout", "-b", "stale-branch"], in: seedURL)
    _ = try await Git.run(["push", "-u", "origin", "stale-branch"], in: seedURL)

    // Local repo without remotes
    try FileManager.default.createDirectory(at: localURL, withIntermediateDirectories: true)
    _ = try await Git.run(["init", "-b", "main"], in: localURL)

    // Add remote WITH fetch=true -> should immediately populate remote branches
    try await RemoteCommand.add(name: "upstream", url: bareURL.path, fetch: true, noTags: false, in: localURL)
    let fetchedBranches = Branches.parse(try await Git.run(Branches.args, in: localURL))
    #expect(fetchedBranches.contains(where: { $0.name == "upstream/main" }))
    #expect(fetchedBranches.contains(where: { $0.name == "upstream/stale-branch" }))

    // Delete stale-branch on bare remote, then prune upstream
    _ = try await Git.run(["push", "origin", "--delete", "stale-branch"], in: seedURL)
    try await RemoteCommand.prune(name: "upstream", in: localURL)
    let afterPrune = Branches.parse(try await Git.run(Branches.args, in: localURL))
    #expect(!afterPrune.contains(where: { $0.name == "upstream/stale-branch" }))

    // Edit remote (rename upstream -> mirror)
    let currentRemotes = Remotes.parse(try await Git.run(Remotes.args, in: localURL))
    let upstream = try #require(currentRemotes.first(where: { $0.name == "upstream" }))
    try await RemoteCommand.edit(original: upstream, newName: "mirror", newURL: bareURL.path, in: localURL)
    let renamedRemotes = Remotes.parse(try await Git.run(Remotes.args, in: localURL))
    #expect(renamedRemotes.contains(where: { $0.name == "mirror" }))
    #expect(!renamedRemotes.contains(where: { $0.name == "upstream" }))

    // Delete remote
    try await RemoteCommand.delete(name: "mirror", in: localURL)
    let afterDelete = Remotes.parse(try await Git.run(Remotes.args, in: localURL))
    #expect(afterDelete.isEmpty)
}
