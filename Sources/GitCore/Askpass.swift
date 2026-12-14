import Foundation

/// Helpers for GIT_ASKPASS / SSH_ASKPASS credential prompts, mirrors Views/Askpass.axaml and App.axaml.cs.
public enum Askpass {
    public static let envFlagKey = "SOURCEGIT_LAUNCH_AS_ASKPASS"
    public static let envFlagValue = "TRUE"

    public struct Prompt: Equatable, Sendable {
        public let rawPrompt: String
        public let message: String
        public let hostOrTarget: String
        public let isSecret: Bool

        public init(rawPrompt: String, message: String, hostOrTarget: String, isSecret: Bool) {
            self.rawPrompt = rawPrompt
            self.message = message
            self.hostOrTarget = hostOrTarget
            self.isSecret = isSecret
        }
    }

    public static func isAskpassInvocation(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        environment[envFlagKey] == envFlagValue
    }

    public static func parsePrompt(_ raw: String, homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path) -> Prompt {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        // e.g. "Enter passphrase for key '/Users/alice/.ssh/id_ed25519':"
        if let range = trimmed.range(of: "Enter passphrase for key ", options: [.caseInsensitive]) {
            var target = String(trimmed[range.upperBound...])
                .trimmingCharacters(in: CharacterSet(charactersIn: " :'\""))
            target = abbreviatingHome(target, home: homeDirectory)
            return Prompt(
                rawPrompt: raw,
                message: "Enter passphrase for key \(target)",
                hostOrTarget: target,
                isSecret: true
            )
        }

        // e.g. "Password for 'https://user@github.com':"
        if let range = trimmed.range(of: "Password for ", options: [.caseInsensitive]) {
            let target = String(trimmed[range.upperBound...])
                .trimmingCharacters(in: CharacterSet(charactersIn: " :'\""))
            return Prompt(
                rawPrompt: raw,
                message: "Enter the password for \(target)",
                hostOrTarget: target,
                isSecret: true
            )
        }

        // e.g. "Username for 'https://github.com':"
        if let range = trimmed.range(of: "Username for ", options: [.caseInsensitive]) {
            let target = String(trimmed[range.upperBound...])
                .trimmingCharacters(in: CharacterSet(charactersIn: " :'\""))
            return Prompt(
                rawPrompt: raw,
                message: "Enter username for \(target)",
                hostOrTarget: target,
                isSecret: false
            )
        }

        // e.g. "git@github.com's password:"
        if let range = trimmed.range(of: "'s password", options: [.caseInsensitive]) {
            let target = String(trimmed[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            return Prompt(
                rawPrompt: raw,
                message: "Enter the password for \(target)",
                hostOrTarget: target,
                isSecret: true
            )
        }

        let fallback = trimmed.isEmpty ? "Enter credentials" : trimmed
        return Prompt(
            rawPrompt: raw,
            message: fallback,
            hostOrTarget: fallback,
            isSecret: true
        )
    }

    private static func abbreviatingHome(_ path: String, home: String) -> String {
        guard !home.isEmpty else { return path }
        let cleanHome = home.hasSuffix("/") ? String(home.dropLast()) : home
        if path == cleanHome { return "~" }
        if path.hasPrefix(cleanHome + "/") {
            return "~" + path.dropFirst(cleanHome.count)
        }
        return path
    }
}
