import Foundation
import GitCore
import Testing

@Test func commitSignatureArgsMatchFormat() {
    #expect(CommitSignatureCommand.verifyArgs(for: "abc123") == [
        "log", "-1", "--no-show-signature", "--format=%G?%n%GS%n%GK%n%GT%n%GG", "abc123",
    ])
    #expect(CommitSignatureCommand.verifyArgs(for: "abc123", useFakeSignersFile: true) == [
        "-c", "gpg.ssh.allowedSignersFile=/dev/null",
        "log", "-1", "--no-show-signature", "--format=%G?%n%GS%n%GK%n%GT%n%GG", "abc123",
    ])
}

@Test func commitSignatureParsesGPGAndSSHStatuses() {
    let gpgGood = """
    G
    Alex Rivera <alex@example.com>
    4AEE18F83AFDEB23
    ultimate
    gpg: Signature made Mon Oct 12 10:00:00 2026 CEST
    gpg: Good signature from "Alex Rivera <alex@example.com>" [ultimate]
    """
    let parsedGPG = CommitSignatureCommand.parse(gpgGood)
    #expect(parsedGPG?.status == .good)
    #expect(parsedGPG?.format == .gpg)
    #expect(parsedGPG?.signer == "Alex Rivera <alex@example.com>")
    #expect(parsedGPG?.key == "4AEE18F83AFDEB23")
    #expect(parsedGPG?.trustLevel == "ultimate")
    #expect(parsedGPG?.status.badgeLabel == "Verified")

    let sshGood = """
    G
    alex@example.com
    SHA256:abcdef1234567890
    undefined
    Good "git" signature for alex@example.com with ED25519 key SHA256:abcdef1234567890
    """
    let parsedSSH = CommitSignatureCommand.parse(sshGood)
    #expect(parsedSSH?.status == .good)
    #expect(parsedSSH?.format == .ssh)
    #expect(parsedSSH?.key == "SHA256:abcdef1234567890")

    let expiredKey = "Y\nSam Chen\nDEADBEEF\nfull\ngpg: Good signature"
    #expect(CommitSignatureCommand.parse(expiredKey)?.status == .expiredKey)

    let revokedKey = "R\nSam Chen\nDEADBEEF\nnever\ngpg: Good signature"
    #expect(CommitSignatureCommand.parse(revokedKey)?.status == .revokedKey)

    let badSig = "B\n\nDEADBEEF\nnever\ngpg: BAD signature"
    #expect(CommitSignatureCommand.parse(badSig)?.status == .bad)

    let cannotVerify = "E\n\n99887766\nundefined\ngpg: Can't check signature: No public key"
    #expect(CommitSignatureCommand.parse(cannotVerify)?.status == .cannotVerify)

    let unsigned = "N\n\n\nundefined\n"
    #expect(CommitSignatureCommand.parse(unsigned) == nil)
}

@Test func commitSignatureProbesRepoSigningConfigAndUnsignedCommit() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sg-sig-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    _ = try await Git.run(["init", "-b", "main"], in: dir)
    _ = try await Git.run(["config", "user.name", "Test User"], in: dir)
    _ = try await Git.run(["config", "user.email", "test@example.com"], in: dir)
    _ = try await Git.run(["config", "commit.gpgsign", "false"], in: dir)

    let file = dir.appendingPathComponent("hello.txt")
    try "hello\n".write(to: file, atomically: true, encoding: .utf8)
    _ = try await Git.run(["add", "hello.txt"], in: dir)
    _ = try await Git.run(["commit", "-m", "Unsigned commit"], in: dir)
    let sha = try await Git.run(["rev-parse", "HEAD"], in: dir).trimmingCharacters(in: .whitespacesAndNewlines)

    let sig = await CommitSignatureCommand.load(sha: sha, in: dir)
    #expect(sig == nil)

    let disabledConfig = await CommitSignatureCommand.loadSigningConfig(in: dir)
    #expect(disabledConfig.isEnabled == false)

    _ = try await Git.run(["config", "commit.gpgsign", "true"], in: dir)
    _ = try await Git.run(["config", "gpg.format", "ssh"], in: dir)
    _ = try await Git.run(["config", "user.signingkey", "~/.ssh/id_ed25519.pub"], in: dir)

    let enabledConfig = await CommitSignatureCommand.loadSigningConfig(in: dir)
    #expect(enabledConfig.isEnabled == true)
    #expect(enabledConfig.format == .ssh)
    #expect(enabledConfig.signingKey == "~/.ssh/id_ed25519.pub")
}
