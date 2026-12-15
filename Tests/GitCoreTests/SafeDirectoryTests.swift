import Foundation
import Testing
@testable import GitCore

@Test func safeDirectoryDetectsDubiousOwnershipErrors() {
    let gitStderr = """
    fatal: detected dubious ownership in repository at '/Volumes/Shared/team-project'
    To add an exception for this directory, call:

    \tgit config --global --add safe.directory /Volumes/Shared/team-project
    """
    #expect(SafeDirectoryCommand.isDubiousOwnership(gitStderr))
    #expect(SafeDirectoryCommand.isDubiousOwnership("fatal: unsafe repository ('/tmp/foo' is owned by someone else)"))
    #expect(SafeDirectoryCommand.isDubiousOwnership("FATAL: DETECTED DUBIOUS OWNERSHIP in repository"))
    #expect(!SafeDirectoryCommand.isDubiousOwnership("fatal: not a git repository (or any of the parent directories): .git"))
    #expect(!SafeDirectoryCommand.isDubiousOwnership(""))
}

@Test func safeDirectoryParsesSuggestedValueAndFirstLine() {
    let gitStderr = """
    fatal: detected dubious ownership in repository at '/Volumes/Shared/it's!repo'
    To add an exception for this directory, call:

    \tgit config --global --add safe.directory '/Volumes/Shared/it'\\''s'\\!'repo'
    """
    #expect(SafeDirectoryCommand.firstErrorLine(gitStderr) == "fatal: detected dubious ownership in repository at '/Volumes/Shared/it's!repo'")
    #expect(SafeDirectoryCommand.suggestedDirectory(for: "/fallback", from: gitStderr) == "/Volumes/Shared/it's!repo")

    let unquoted = "\tgit config --global --add safe.directory /Volumes/Shared/team-project\n"
    #expect(SafeDirectoryCommand.suggestedDirectory(for: "/fallback", from: unquoted) == "/Volumes/Shared/team-project")

    let doubleQuoted = "\tgit config --global --add safe.directory \"/Volumes/Shared/my project\"\n"
    #expect(SafeDirectoryCommand.suggestedDirectory(for: "/fallback", from: doubleQuoted) == "/Volumes/Shared/my project")

    // Falls back to normalized path when git hint is absent.
    #expect(SafeDirectoryCommand.suggestedDirectory(for: "/tmp/some-repo///", from: "fatal: unsafe repository") == "/tmp/some-repo")
}

@Test func safeDirectoryBuildsExpectedArgs() {
    #expect(
        SafeDirectoryCommand.addArgs(directory: "/Volumes/Shared/repo")
            == ["config", "--global", "--add", "safe.directory", "/Volumes/Shared/repo"]
    )
}

@Test func safeDirectoryAddsPathToTemporaryGlobalConfig() async throws {
    let tempConfig = URL(fileURLWithPath: "/tmp/sourcegit-safe-dir-\(UUID().uuidString).gitconfig")
    defer { try? FileManager.default.removeItem(at: tempConfig) }

    let repoPath = "/tmp/sourcegit-untrusted-repo"
    try await SafeDirectoryCommand.add(directory: repoPath, globalFile: tempConfig)

    let contents = try String(contentsOf: tempConfig, encoding: .utf8)
    #expect(contents.contains("[safe]"))
    #expect(contents.contains("directory = \(repoPath)"))

    let out = try await Git.runCapture(
        ["config", "--global", "--get-all", "safe.directory"],
        in: FileManager.default.homeDirectoryForCurrentUser,
        extraEnv: ["GIT_CONFIG_GLOBAL": tempConfig.path]
    )
    #expect(out.exitCode == 0)
    let lines = out.stdout.split(whereSeparator: \.isNewline).map(String.init)
    #expect(lines.contains(repoPath))
}
