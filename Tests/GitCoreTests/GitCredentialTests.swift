import Foundation
import Testing
@testable import GitCore

/// A repository whose only credential helper is `script` (the empty value drops the system and global helpers,
/// so the user's Keychain is never asked). The helper sees what git sends in `request.txt`.
private func makeRepo(helper script: String) async throws -> URL {
    let repo = FileManager.default.temporaryDirectory.appendingPathComponent("credential-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    _ = try await Git.run(["init", "-q"], in: repo)
    let helper = repo.appendingPathComponent("helper.sh")
    try Data("#!/bin/sh\n[ \"$1\" = get ] || exit 0\ncat > \"\(repo.path)/request.txt\"\n\(script)\n".utf8).write(to: helper)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)
    _ = try await Git.run(["config", "credential.helper", ""], in: repo)
    _ = try await Git.run(["config", "--add", "credential.helper", helper.path], in: repo)
    return repo
}

private let url = URL(string: "https://cairn-test.invalid/org/repo.git")!

@Suite("GitCredential")
struct GitCredentialTests {
    @Test("fill returns what the helper stores and sends it the host and protocol")
    func fillReadsHelper() async throws {
        let repo = try await makeRepo(helper: "echo username=alice; echo password=s3=cret")
        let cred = try #require(await GitCredential.fill(for: url, in: repo))
        #expect(cred == GitCredentialValue(username: "alice", password: "s3=cret"))
        let request = try String(contentsOf: repo.appendingPathComponent("request.txt"), encoding: .utf8)
        #expect(request.contains("protocol=https\n"))
        #expect(request.contains("host=cairn-test.invalid\n"))
    }

    @Test("fill gives nil without prompting when no credential is stored")
    func fillWithoutCredential() async throws {
        let repo = try await makeRepo(helper: "exit 0")
        #expect(await GitCredential.fill(for: url, in: repo) == nil)
    }

    @Test("fill gives up after the timeout when the helper hangs")
    func fillTimesOut() async throws {
        let repo = try await makeRepo(helper: "sleep 30")
        let start = Date()
        #expect(await GitCredential.fill(for: url, in: repo, timeoutSeconds: 0.5) == nil)
        #expect(Date().timeIntervalSince(start) < 10)
    }

    @Test("parseOutput keeps '=' in values, skips other lines, needs a password")
    func parseEdges() {
        #expect(GitCredential.parseOutput("junk\nusername=bob\r\npassword=a=b=\n") == GitCredentialValue(username: "bob", password: "a=b="))
        #expect(GitCredential.parseOutput("password=tok\n") == GitCredentialValue(username: "", password: "tok"))
        #expect(GitCredential.parseOutput("username=bob\npassword=\n") == nil)
    }

    @Test("requestInput keeps the port and leaves out an empty path")
    func requestEdges() throws {
        let withPort = try #require(URL(string: "http://git.corp:8443/"))
        #expect(GitCredential.requestInput(for: withPort) == "protocol=http\nhost=git.corp:8443\n\n")
    }
}
