import Foundation
import Testing
@testable import GitCore

@Test func sourceGitURLBuildsAndParsesEncodedPaths() throws {
    let path = "/Users/dev/My Projects/repo with spaces & #1"
    let url = try #require(SourceGitURL.openURL(forPath: path))
    #expect(url.scheme == "sourcegit")
    #expect(url.host == "open")
    #expect(SourceGitURL.parse(url) == .open(path: path))
}

@Test func sourceGitURLRejectsInvalidSchemesHostsAndMissingPath() throws {
    #expect(SourceGitURL.openURL(forPath: "   ") == nil)
    #expect(SourceGitURL.parse(try #require(URL(string: "https://open?path=/tmp"))) == nil)
    #expect(SourceGitURL.parse(try #require(URL(string: "sourcegit://clone?path=/tmp"))) == nil)
    #expect(SourceGitURL.parse(try #require(URL(string: "sourcegit://open"))) == nil)
    #expect(SourceGitURL.parse(try #require(URL(string: "sourcegit://open?path="))) == nil)
}

@Test func sourceGitURLResolvesRelativeSymlinkAndGitRepoRoot() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("sourcegit-url-\(UUID().uuidString)")
    let repoDir = base.appendingPathComponent("my-repo", isDirectory: true)
    let nestedDir = repoDir.appendingPathComponent("Sources/App", isDirectory: true)
    let nestedFile = nestedDir.appendingPathComponent("Main.swift")
    let symlinkDir = base.appendingPathComponent("repo-link")

    try FileManager.default.createDirectory(at: nestedDir, withIntermediateDirectories: true)
    try Data("print(1)\n".utf8).write(to: nestedFile)
    try FileManager.default.createSymbolicLink(at: symlinkDir, withDestinationURL: nestedDir)
    defer { try? FileManager.default.removeItem(at: base) }

    // Relative path resolves against current directory.
    let relativeResolved = SourceGitURL.resolveLocalPath("my-repo/Sources/App", relativeTo: base.path)
    #expect(relativeResolved.path == nestedDir.resolvingSymlinksInPath().standardizedFileURL.path)

    // Symlink resolves to real target.
    let linkResolved = SourceGitURL.resolveLocalPath(symlinkDir.path)
    #expect(linkResolved.path == nestedDir.resolvingSymlinksInPath().standardizedFileURL.path)

    // Plain file resolves to parent folder when not in a git repo.
    let plainFolder = await SourceGitURL.resolveRepositoryOrFolder(at: nestedFile)
    #expect(plainFolder.path == nestedDir.resolvingSymlinksInPath().standardizedFileURL.path)

    // After git init, nested file or symlink resolves to the repository root.
    try await InitCommand.initialize(at: repoDir)
    let fromFile = await SourceGitURL.resolveRepositoryOrFolder(at: nestedFile)
    let fromLink = await SourceGitURL.resolveRepositoryOrFolder(at: symlinkDir)
    let expectedRoot = repoDir.resolvingSymlinksInPath().standardizedFileURL.path
    #expect(fromFile.path == expectedRoot)
    #expect(fromLink.path == expectedRoot)
}

@Test func sgitCLIArgumentParsingAndAppBundleDetection() {
    #expect(SGitCLI.parse(arguments: ["sgit"]) == .success(.open(path: ".")))
    #expect(SGitCLI.parse(arguments: ["sgit", "/tmp/repo"]) == .success(.open(path: "/tmp/repo")))
    #expect(SGitCLI.parse(arguments: ["sgit", "--help"]) == .success(.help))
    #expect(SGitCLI.parse(arguments: ["sgit", "-h"]) == .success(.help))
    #expect(SGitCLI.parse(arguments: ["sgit", "--version"]) == .success(.version))
    #expect(SGitCLI.parse(arguments: ["sgit", "-v"]) == .success(.version))
    #expect(SGitCLI.parse(arguments: ["sgit", "--", "-weird-dir"]) == .success(.open(path: "-weird-dir")))

    if case .failure(let err) = SGitCLI.parse(arguments: ["sgit", "--unknown"]) {
        #expect(err.message.contains("Unknown option"))
    } else {
        Issue.record("expected unknown option to fail")
    }

    if case .failure(let err) = SGitCLI.parse(arguments: ["sgit", "a", "b"]) {
        #expect(err.message.contains("at most one path"))
    } else {
        Issue.record("expected extra positional args to fail")
    }

    #expect(SGitCLI.helpText(version: "0.1").contains("USAGE:"))
    #expect(SGitCLI.versionText(version: "0.1") == "sgit 0.1")

    let bundled = SGitCLI.enclosingAppBundle(forExecutablePath: "/Applications/SourceGit.app/Contents/MacOS/sgit")
    #expect(bundled?.path == "/Applications/SourceGit.app")
    #expect(SGitCLI.enclosingAppBundle(forExecutablePath: "/usr/local/bin/sgit") == nil)
}

@Test func cliInstallerInstallsDetectsReplacesAndUninstallsInTempDirectory() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("sourcegit-cli-\(UUID().uuidString)")
    let appMacOS = base.appendingPathComponent("SourceGit.app/Contents/MacOS", isDirectory: true)
    let otherAppMacOS = base.appendingPathComponent("OtherSourceGit.app/Contents/MacOS", isDirectory: true)
    let binDir = base.appendingPathComponent("bin", isDirectory: true)
    let fakeBinary = appMacOS.appendingPathComponent("sgit")
    let otherBinary = otherAppMacOS.appendingPathComponent("sgit")

    try FileManager.default.createDirectory(at: appMacOS, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: otherAppMacOS, withIntermediateDirectories: true)
    try Data("#!/bin/sh\n".utf8).write(to: fakeBinary)
    try Data("#!/bin/sh\n".utf8).write(to: otherBinary)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeBinary.path)
    defer { try? FileManager.default.removeItem(at: base) }

    // Initially not installed.
    let initial = CLIInstaller.status(in: binDir, expectedTarget: fakeBinary)
    #expect(initial == .notInstalled(expectedURL: binDir.appendingPathComponent("sgit").standardizedFileURL))

    // Install creates missing binDir and symlink.
    let link = try CLIInstaller.install(binaryURL: fakeBinary, into: binDir)
    #expect(link.path == binDir.appendingPathComponent("sgit").standardizedFileURL.path)
    if case .installed(let symlinkURL, _) = CLIInstaller.status(in: binDir, expectedTarget: fakeBinary) {
        #expect(symlinkURL.path == link.path)
    } else {
        Issue.record("expected status to be .installed")
    }

    // Detecting against a different binary reports .installedElsewhere.
    if case .installedElsewhere(let symlinkURL, _) = CLIInstaller.detect(in: [binDir], expectedTarget: otherBinary) {
        #expect(symlinkURL.path == link.path)
    } else {
        Issue.record("expected .installedElsewhere when pointing to another binary")
    }

    // Re-installing updates the symlink target.
    try CLIInstaller.install(binaryURL: otherBinary, into: binDir)
    if case .installed = CLIInstaller.status(in: binDir, expectedTarget: otherBinary) {
        // ok
    } else {
        Issue.record("expected status to be .installed after updating symlink")
    }

    // Uninstall removes the symlink cleanly.
    try CLIInstaller.uninstall(from: binDir)
    #expect(CLIInstaller.status(in: binDir, expectedTarget: otherBinary) == .notInstalled(expectedURL: link))

    // Conflict with a regular file refuses both install and uninstall.
    try Data("regular file".utf8).write(to: link)
    #expect(CLIInstaller.status(in: binDir, expectedTarget: fakeBinary) == .conflict(existingURL: link))
    #expect(throws: CLIInstallError.existingFileIsNotSymlink(link)) {
        try CLIInstaller.install(binaryURL: fakeBinary, into: binDir)
    }
    #expect(throws: CLIInstallError.existingFileIsNotSymlink(link)) {
        try CLIInstaller.uninstall(from: binDir)
    }
    #expect(FileManager.default.fileExists(atPath: link.path))
}
