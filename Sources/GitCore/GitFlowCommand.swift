import Foundation

public enum GitFlowBranchType: String, CaseIterable, Identifiable, Sendable {
    case feature
    case release
    case hotfix

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .feature: "Feature"
        case .release: "Release"
        case .hotfix: "Hotfix"
        }
    }
}

/// Parsed git-flow configuration, mirroring C# `Models/GitFlow.cs`.
public struct GitFlowConfig: Equatable, Sendable {
    public var productionBranch: String
    public var developmentBranch: String
    public var featurePrefix: String
    public var releasePrefix: String
    public var hotfixPrefix: String
    public var versionTagPrefix: String

    public init(
        productionBranch: String = "",
        developmentBranch: String = "",
        featurePrefix: String = "",
        releasePrefix: String = "",
        hotfixPrefix: String = "",
        versionTagPrefix: String = ""
    ) {
        self.productionBranch = productionBranch
        self.developmentBranch = developmentBranch
        self.featurePrefix = featurePrefix
        self.releasePrefix = releasePrefix
        self.hotfixPrefix = hotfixPrefix
        self.versionTagPrefix = versionTagPrefix
    }

    public static let empty = GitFlowConfig()

    public var isValid: Bool {
        !productionBranch.isEmpty
            && !developmentBranch.isEmpty
            && !featurePrefix.isEmpty
            && !releasePrefix.isEmpty
            && !hotfixPrefix.isEmpty
    }

    public func prefix(for type: GitFlowBranchType) -> String {
        switch type {
        case .feature: featurePrefix
        case .release: releasePrefix
        case .hotfix: hotfixPrefix
        }
    }

    public func branchType(for branchName: String) -> GitFlowBranchType? {
        guard isValid else { return nil }
        if branchName.hasPrefix(featurePrefix) { return .feature }
        if branchName.hasPrefix(releasePrefix) { return .release }
        if branchName.hasPrefix(hotfixPrefix) { return .hotfix }
        return nil
    }

    public func shortName(for branchName: String, type: GitFlowBranchType) -> String {
        let p = prefix(for: type)
        if !p.isEmpty, branchName.hasPrefix(p) {
            return String(branchName.dropFirst(p.count))
        }
        return branchName
    }

    public static func parse(config: [String: String]) -> GitFlowConfig {
        var result = GitFlowConfig()

        // Try git-flow-next style first
        if config["gitflow.initialized"]?.lowercased() == "true" {
            for (key, value) in config where key.hasPrefix("gitflow.branch.") {
                let tail = String(key.dropFirst("gitflow.branch.".count))
                if tail.hasSuffix(".type"), value == "base" {
                    let branch = String(tail.dropLast(".type".count))
                    if config["gitflow.branch.\(branch).parent"] != nil {
                        result.developmentBranch = branch
                    } else {
                        result.productionBranch = branch
                    }
                } else if tail.hasSuffix(".prefix") {
                    let kind = String(tail.dropLast(".prefix".count))
                    switch kind {
                    case "feature": result.featurePrefix = value
                    case "release": result.releasePrefix = value
                    case "hotfix": result.hotfixPrefix = value
                    default: break
                    }
                }
            }
        }

        // Fall back to classic git-flow keys
        if !result.isValid {
            result.productionBranch = config["gitflow.branch.master"] ?? ""
            result.developmentBranch = config["gitflow.branch.develop"] ?? ""
            result.featurePrefix = config["gitflow.prefix.feature"] ?? ""
            result.releasePrefix = config["gitflow.prefix.release"] ?? ""
            result.hotfixPrefix = config["gitflow.prefix.hotfix"] ?? ""
            result.versionTagPrefix = config["gitflow.prefix.versiontag"] ?? ""
        }

        return result
    }
}

/// Git-flow CLI command builder and runner, mirroring C# `Commands/GitFlow.cs`.
public enum GitFlowCommand {
    public static func initNextArgs(
        production: String,
        develop: String,
        feature: String,
        release: String,
        hotfix: String,
        tag: String
    ) -> [String] {
        var args = [
            "flow", "init", "--preset=classic",
            "--main=\(production)",
            "--develop=\(develop)",
            "--feature=\(feature)",
            "--bugfix=bugfix/",
            "--release=\(release)",
            "--hotfix=\(hotfix)",
            "--support=support/",
        ]
        if !tag.isEmpty {
            args.append("--tag=\(tag)")
        }
        return args
    }

    public static let initLegacyArgs: [String] = ["flow", "init", "-d"]

    public static func startArgs(type: GitFlowBranchType, name: String, baseBranch: String? = nil) -> [String] {
        var args = ["flow", type.rawValue, "start", name]
        if let baseBranch, !baseBranch.isEmpty {
            args.append(baseBranch)
        }
        return args
    }

    public static func finishArgs(
        type: GitFlowBranchType,
        name: String,
        rebase: Bool = false,
        squash: Bool = false,
        keepBranch: Bool = false
    ) -> [String] {
        var args = ["flow", type.rawValue, "finish"]
        if rebase { args.append("--rebase") }
        if squash { args.append("--squash") }
        if keepBranch { args.append("--keep") }
        args.append(name)
        return args
    }

    public static func loadConfig(in repo: URL) async -> GitFlowConfig {
        guard let output = try? await Git.run(["config", "--local", "--list"], in: repo) else {
            return .empty
        }
        var map: [String: String] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            guard let eq = line.firstIndex(of: "=") else { continue }
            let k = String(line[..<eq])
            let v = String(line[line.index(after: eq)...])
            map[k] = v
        }
        return GitFlowConfig.parse(config: map)
    }

    public static func initialize(
        production: String,
        develop: String,
        feature: String,
        release: String,
        hotfix: String,
        tag: String,
        in repo: URL
    ) async throws {
        let pairs: [(String, String)] = [
            ("gitflow.branch.master", production),
            ("gitflow.branch.develop", develop),
            ("gitflow.prefix.feature", feature),
            ("gitflow.prefix.bugfix", "bugfix/"),
            ("gitflow.prefix.release", release),
            ("gitflow.prefix.hotfix", hotfix),
            ("gitflow.prefix.support", "support/"),
            ("gitflow.prefix.versiontag", tag),
        ]
        for (key, value) in pairs {
            _ = try await Git.run(["config", "--local", key, value], in: repo)
        }
        _ = try await Git.run(initLegacyArgs, in: repo)
    }

    public static func start(type: GitFlowBranchType, name: String, baseBranch: String? = nil, in repo: URL) async throws {
        _ = try await Git.run(startArgs(type: type, name: name, baseBranch: baseBranch), in: repo)
    }

    public static func finish(
        type: GitFlowBranchType,
        name: String,
        rebase: Bool,
        squash: Bool,
        keepBranch: Bool,
        in repo: URL
    ) async throws {
        _ = try await Git.run(
            finishArgs(type: type, name: name, rebase: rebase, squash: squash, keepBranch: keepBranch),
            in: repo
        )
    }
}
