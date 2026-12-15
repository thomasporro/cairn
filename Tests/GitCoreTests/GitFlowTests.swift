import Testing
@testable import GitCore

@Test func gitFlowArgsMatchCSharp() {
    #expect(GitFlowCommand.initLegacyArgs == ["flow", "init", "-d"])
    #expect(GitFlowCommand.initNextArgs(
        production: "main",
        develop: "develop",
        feature: "feature/",
        release: "release/",
        hotfix: "hotfix/",
        tag: "v"
    ) == [
        "flow", "init", "--preset=classic",
        "--main=main", "--develop=develop",
        "--feature=feature/", "--bugfix=bugfix/",
        "--release=release/", "--hotfix=hotfix/",
        "--support=support/", "--tag=v",
    ])
    #expect(GitFlowCommand.startArgs(type: .feature, name: "login") == ["flow", "feature", "start", "login"])
    #expect(GitFlowCommand.startArgs(type: .release, name: "1.2.0", baseBranch: "develop")
        == ["flow", "release", "start", "1.2.0", "develop"])
    #expect(GitFlowCommand.finishArgs(type: .hotfix, name: "1.2.1", rebase: false, squash: true, keepBranch: true)
        == ["flow", "hotfix", "finish", "--squash", "--keep", "1.2.1"])
    #expect(GitFlowCommand.finishArgs(type: .feature, name: "login", rebase: true, squash: false, keepBranch: false)
        == ["flow", "feature", "finish", "--rebase", "login"])
}

@Test func gitFlowConfigParsesClassicAndNextLayouts() {
    let classic = GitFlowConfig.parse(config: [
        "gitflow.branch.master": "main",
        "gitflow.branch.develop": "develop",
        "gitflow.prefix.feature": "feature/",
        "gitflow.prefix.release": "release/",
        "gitflow.prefix.hotfix": "hotfix/",
        "gitflow.prefix.versiontag": "v",
    ])
    #expect(classic.isValid)
    #expect(classic.branchType(for: "feature/oauth") == .feature)
    #expect(classic.shortName(for: "feature/oauth", type: .feature) == "oauth")
    #expect(classic.branchType(for: "release/1.0") == .release)
    #expect(classic.branchType(for: "hotfix/crash") == .hotfix)
    #expect(classic.branchType(for: "main") == nil)

    let next = GitFlowConfig.parse(config: [
        "gitflow.initialized": "true",
        "gitflow.branch.main.type": "base",
        "gitflow.branch.develop.type": "base",
        "gitflow.branch.develop.parent": "main",
        "gitflow.branch.feature.prefix": "feat/",
        "gitflow.branch.release.prefix": "rel/",
        "gitflow.branch.hotfix.prefix": "fix/",
    ])
    #expect(next.isValid)
    #expect(next.productionBranch == "main")
    #expect(next.developmentBranch == "develop")
    #expect(next.branchType(for: "feat/ui") == .feature)
}
