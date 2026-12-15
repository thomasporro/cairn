import Foundation

/// Verification status mapped from Git's `%G?` format code (mirrors C# `CommitSignInfo`).
public enum CommitSignatureStatus: String, Hashable, Sendable {
    /// `G`: valid signature from a trusted key.
    case good = "G"
    /// `U`: valid signature with unknown validity.
    case unknownValidity = "U"
    /// `X`: valid signature that has expired.
    case expiredSignature = "X"
    /// `Y`: valid signature made by an expired key.
    case expiredKey = "Y"
    /// `R`: valid signature made by a revoked key.
    case revokedKey = "R"
    /// `B`: bad signature.
    case bad = "B"
    /// `E`: signature could not be checked (e.g. missing public key).
    case cannotVerify = "E"
    /// `N`: no signature.
    case unsigned = "N"

    public init(gitCode: Character) {
        self = CommitSignatureStatus(rawValue: String(gitCode)) ?? .unsigned
    }

    public var isSigned: Bool { self != .unsigned }

    public var badgeLabel: String {
        switch self {
        case .good: "Verified"
        case .unknownValidity: "Valid (Unknown Trust)"
        case .expiredSignature: "Expired"
        case .expiredKey: "Expired Key"
        case .revokedKey: "Revoked Key"
        case .bad: "Bad Signature"
        case .cannotVerify: "Unverified"
        case .unsigned: "Unsigned"
        }
    }

    public var summary: String {
        switch self {
        case .good: "Good signature."
        case .unknownValidity: "Good signature with unknown validity."
        case .expiredSignature: "Good signature, but the signature has expired."
        case .expiredKey: "Good signature made by an expired key."
        case .revokedKey: "Good signature made by a revoked key."
        case .bad: "Bad signature."
        case .cannotVerify: "Signature cannot be checked (missing or untrusted key)."
        case .unsigned: "No signature."
        }
    }
}

/// Cryptographic signing format configured in Git or detected from signature output.
public enum CommitSignatureFormat: String, Hashable, Sendable {
    case gpg = "openpgp"
    case ssh = "ssh"
    case x509 = "x509"
    case unknown = "unknown"

    public var displayName: String {
        switch self {
        case .gpg: "GPG"
        case .ssh: "SSH"
        case .x509: "X.509"
        case .unknown: "Signature"
        }
    }

    public static func fromConfig(_ raw: String?) -> CommitSignatureFormat {
        switch (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "", "openpgp", "gpg": return .gpg
        case "ssh": return .ssh
        case "x509": return .x509
        default: return .unknown
        }
    }
}

/// Parsed signature verification details for a single commit.
public struct CommitSignature: Hashable, Sendable {
    public let status: CommitSignatureStatus
    public let signer: String
    public let key: String
    public let trustLevel: String
    public let format: CommitSignatureFormat

    public var isSigned: Bool { status.isSigned }
    public var hasSigner: Bool { !signer.isEmpty }

    public init(
        status: CommitSignatureStatus,
        signer: String = "",
        key: String = "",
        trustLevel: String = "",
        format: CommitSignatureFormat = .gpg
    ) {
        self.status = status
        self.signer = signer
        self.key = key
        self.trustLevel = trustLevel
        self.format = format
    }
}

/// Repository signing configuration probed from `git config`.
public struct CommitSigningConfig: Hashable, Sendable {
    public let isEnabled: Bool
    public let format: CommitSignatureFormat
    public let signingKey: String

    public static let disabled = CommitSigningConfig(isEnabled: false, format: .gpg, signingKey: "")

    public init(isEnabled: Bool, format: CommitSignatureFormat = .gpg, signingKey: String = "") {
        self.isEnabled = isEnabled
        self.format = format
        self.signingKey = signingKey
    }
}

/// Queries commit signature verification (`%G?`, `%GS`, `%GK`, `%GT`, `%GG`) and repo signing config.
public enum CommitSignatureCommand {
    public static func verifyArgs(for sha: String, useFakeSignersFile: Bool = false) -> [String] {
        var args: [String] = []
        if useFakeSignersFile {
            args += ["-c", "gpg.ssh.allowedSignersFile=/dev/null"]
        }
        args += ["log", "-1", "--no-show-signature", "--format=%G?%n%GS%n%GK%n%GT%n%GG", sha]
        return args
    }

    public static func parse(_ output: String) -> CommitSignature? {
        let normalized = output.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let firstLine = lines.first, let code = firstLine.first else {
            return nil
        }

        let status = CommitSignatureStatus(gitCode: code)
        guard status.isSigned else {
            return nil
        }

        let signer = lines.count > 1 ? lines[1].trimmingCharacters(in: .whitespaces) : ""
        let key = lines.count > 2 ? lines[2].trimmingCharacters(in: .whitespaces) : ""
        let trustLevel = lines.count > 3 ? lines[3].trimmingCharacters(in: .whitespaces) : ""
        let rawMessage = lines.count > 4 ? lines[4...].joined(separator: "\n") : ""
        let format = detectFormat(key: key, rawMessage: rawMessage)

        return CommitSignature(
            status: status,
            signer: signer,
            key: key,
            trustLevel: trustLevel,
            format: format
        )
    }

    public static func detectFormat(key: String, rawMessage: String) -> CommitSignatureFormat {
        let lowerMsg = rawMessage.lowercased()
        let lowerKey = key.lowercased()
        if lowerKey.hasPrefix("sha256:")
            || lowerMsg.contains("good \"git\" signature")
            || lowerMsg.contains("ssh-keygen")
            || lowerMsg.contains("allowed_signers")
            || lowerMsg.contains("gpg.ssh.allowedsignersfile")
            || lowerMsg.contains("with ed25519 key sha256:")
            || lowerMsg.contains("with rsa key sha256:")
            || lowerMsg.contains("with ecdsa key sha256:")
        {
            return .ssh
        }
        if lowerMsg.contains("gpgsm:") || lowerMsg.contains("x.509") {
            return .x509
        }
        if lowerMsg.contains("gpg:") || !key.isEmpty {
            return .gpg
        }
        return .unknown
    }

    public static func load(sha: String, in repo: URL) async -> CommitSignature? {
        // Mirror SourceGit `CommitDetail.cs`: pass a fake allowedSignersFile when none is configured
        // so SSH-signed commits still report signature status cleanly instead of failing.
        let allowedSigners = (try? await Git.run(["config", "--get", "gpg.ssh.allowedSignersFile"], in: repo))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let useFakeSignersFile = allowedSigners.isEmpty
        guard let output = try? await Git.run(verifyArgs(for: sha, useFakeSignersFile: useFakeSignersFile), in: repo) else {
            return nil
        }
        return parse(output)
    }

    /// Probes `commit.gpgsign`, `gpg.format`, and `user.signingkey` in the repository.
    public static func loadSigningConfig(in repo: URL) async -> CommitSigningConfig {
        let rawSign = (try? await Git.run(["config", "--type=bool", "--get", "commit.gpgsign"], in: repo))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let isEnabled = rawSign == "true"
        guard isEnabled else {
            return .disabled
        }

        let rawFormat = try? await Git.run(["config", "--get", "gpg.format"], in: repo)
        let rawKey = (try? await Git.run(["config", "--get", "user.signingkey"], in: repo))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        return CommitSigningConfig(
            isEnabled: true,
            format: CommitSignatureFormat.fromConfig(rawFormat),
            signingKey: rawKey
        )
    }
}
