import Foundation
import Testing
@testable import GitCore

@Test func remoteURLValidationAcceptsHttpsSshScpGitAndLocalPaths() throws {
    // HTTPS / HTTP
    #expect(RemoteCommand.isValidURL("https://github.com/cairn-scm/cairn.git"))
    #expect(RemoteCommand.isValidURL("https://github.com/org/repo"))
    #expect(RemoteCommand.isValidURL("http://git.example.com:8080/team/app.git"))

    // git://
    #expect(RemoteCommand.isValidURL("git://github.com/org/repo.git"))

    // SSH URL
    #expect(RemoteCommand.isValidURL("ssh://git@github.com/org/repo.git"))
    #expect(RemoteCommand.isValidURL("ssh://git@gitlab.example.com:2222/team/sub/repo.git"))
    #expect(RemoteCommand.isSSH("ssh://git@github.com/org/repo.git"))

    // SCP-style SSH
    #expect(RemoteCommand.isValidURL("git@github.com:cairn-scm/cairn.git"))
    #expect(RemoteCommand.isValidURL("git@gitlab.example.com:2222:group/repo"))
    #expect(RemoteCommand.isSSH("git@github.com:cairn-scm/cairn.git"))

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
        .appendingPathComponent("cairn-remote-\(UUID().uuidString)")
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
    #expect(try await RemoteCommand.prune(name: "upstream", in: localURL) == 1)
    #expect(try await RemoteCommand.prune(name: "upstream", in: localURL) == 0)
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

@Test func sshKeyPerRemoteIsStoredRenamedAndRemoved() async throws {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("cairn-sshkey-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: repo) }
    _ = try await Git.run(["init"], in: repo)

    // The fetch fails, so a stored key proves it was written first.
    await #expect(throws: GitError.self) {
        try await RemoteCommand.add(name: "work", url: repo.path + "/missing.git", sshKey: "~/.ssh/id_contoso", in: repo)
    }
    let full = NSHomeDirectory() + "/.ssh/id_contoso"
    #expect(try await Git.run(["config", "--local", "remote.work.sshkey"], in: repo) == full + "\n")

    let work = Remote(name: "work", url: repo.path + "/missing.git")
    try await RemoteCommand.edit(original: work, newName: "contoso.dev", newURL: "git@example.com:contoso/app.git", in: repo)
    #expect(await RemoteCommand.sshKey(for: "contoso.dev", in: repo) == full)
    #expect(await RemoteCommand.sshEnvironment(for: "contoso.dev", in: repo)["GIT_SSH_COMMAND"]?.contains("-i '\(full)'") == true)

    let renamed = Remote(name: "contoso.dev", url: "git@example.com:contoso/app.git")
    try await RemoteCommand.edit(original: renamed, newName: "contoso.dev", newURL: renamed.url, sshKey: "", in: repo)
    #expect(await RemoteCommand.sshKey(for: "contoso.dev", in: repo) == "")
}

@Test func sshKeyPathMustBeAFile() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("cairn key \(UUID().uuidString)")
    try Data().write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    #expect(RemoteCommand.isValidSSHKey(" "))
    #expect(RemoteCommand.isValidSSHKey(file.path))
    #expect(!RemoteCommand.isValidSSHKey(file.path + ".missing"))
    #expect(!RemoteCommand.isValidSSHKey(file.deletingLastPathComponent().path))
    #expect(!RemoteCommand.isValidSSHKey("id_contoso"))
}
