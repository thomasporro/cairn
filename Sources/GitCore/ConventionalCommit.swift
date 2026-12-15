import Foundation

/// Conventional commit type definition, mirroring C# `Models/ConventionalCommitType.cs`.
public struct ConventionalCommitType: Identifiable, Hashable, Codable, Sendable {
    public let name: String
    public let type: String
    public let description: String
    public let prefillShortDesc: String

    public var id: String { type }

    public init(name: String, type: String, description: String, prefillShortDesc: String = "") {
        self.name = name
        self.type = type
        self.description = description
        self.prefillShortDesc = prefillShortDesc
    }

    public static let defaultTypes: [ConventionalCommitType] = [
        ConventionalCommitType(name: "Features", type: "feat", description: "Adding a new feature"),
        ConventionalCommitType(name: "Bug Fixes", type: "fix", description: "Fixing a bug"),
        ConventionalCommitType(name: "Work In Progress", type: "wip", description: "Still being developed and not yet complete"),
        ConventionalCommitType(name: "Reverts", type: "revert", description: "Undoing a previous commit"),
        ConventionalCommitType(name: "Code Refactoring", type: "refactor", description: "Restructuring code without changing its external behavior"),
        ConventionalCommitType(name: "Performance Improvements", type: "perf", description: "Improves performance"),
        ConventionalCommitType(name: "Builds", type: "build", description: "Changes that affect the build system or external dependencies"),
        ConventionalCommitType(name: "Continuous Integrations", type: "ci", description: "Changes to CI configuration files and scripts"),
        ConventionalCommitType(name: "Documentations", type: "docs", description: "Updating documentation"),
        ConventionalCommitType(name: "Styles", type: "style", description: "Elements or code styles without changing the code logic"),
        ConventionalCommitType(name: "Tests", type: "test", description: "Adding or updating tests"),
        ConventionalCommitType(name: "Chores", type: "chore", description: "Other changes that don't modify src or test files"),
    ]
}

/// Builds a conventional commit message matching C# `ViewModels/ConventionalCommitMessageBuilder.cs`.
public struct ConventionalCommitMessage: Equatable, Sendable {
    public var type: String
    public var scope: String
    public var description: String
    public var detail: String
    public var breakingChanges: String
    public var closedIssue: String

    public init(
        type: String,
        scope: String = "",
        description: String = "",
        detail: String = "",
        breakingChanges: String = "",
        closedIssue: String = ""
    ) {
        self.type = type
        self.scope = scope
        self.description = description
        self.detail = detail
        self.breakingChanges = breakingChanges
        self.closedIssue = closedIssue
    }

    public func format() -> String {
        let cleanType = type.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanScope = scope.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDesc = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDetail = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBreaking = breakingChanges.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanClosed = closedIssue.trimmingCharacters(in: .whitespacesAndNewlines)

        var header = cleanType
        if !cleanScope.isEmpty {
            header += "(\(cleanScope))"
        }
        if !cleanBreaking.isEmpty {
            header += "!"
        }
        header += ": \(cleanDesc)"

        var sections: [String] = [header]
        if !cleanDetail.isEmpty {
            sections.append(cleanDetail)
        }
        if !cleanBreaking.isEmpty {
            sections.append("BREAKING CHANGE: \(cleanBreaking)")
        }
        if !cleanClosed.isEmpty {
            sections.append("Closed \(cleanClosed)")
        }

        return sections.joined(separator: "\n\n")
    }
}
