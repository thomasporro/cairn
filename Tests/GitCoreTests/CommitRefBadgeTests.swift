import Foundation
import Testing
@testable import GitCore

@Test func compactAggregatesSingleRemoteTrackingBranch() {
    let branches = [
        Branch(ref: "refs/heads/main", name: "main", isRemote: false, isCurrent: true, upstream: "refs/remotes/origin/main"),
        Branch(ref: "refs/remotes/origin/main", name: "origin/main", isRemote: true),
    ]
    let resolver = CommitRefResolver(branches: branches, tags: [], remotesCount: 1)

    let badges = resolver.badges(for: ["main", "origin/main"], isCommitHead: true, compact: true)
    #expect(badges.count == 1)
    #expect(badges[0].name == "main")
    #expect(badges[0].kind == .head)
    #expect(badges[0].hasSingleRemote == true)
    #expect(badges[0].remotes.count == 1)
    #expect(badges[0].remotes[0].fullName == "origin/main")
    #expect(badges[0].remotes[0].remote == "origin")
    #expect(badges[0].remotes[0].branch == "main")
    #expect(badges[0].remotes[0].differsFromLocalName == false)
    #expect(badges[0].helpText == "main (origin/main)")
}

@Test func compactAggregatesMultipleRemotesForSameBranch() {
    let branches = [
        Branch(ref: "refs/heads/main", name: "main", isRemote: false, isCurrent: true, upstream: "refs/remotes/origin/main"),
        Branch(ref: "refs/remotes/origin/main", name: "origin/main", isRemote: true),
        Branch(ref: "refs/remotes/upstream/main", name: "upstream/main", isRemote: true),
    ]
    let resolver = CommitRefResolver(branches: branches, tags: [], remotesCount: 2)

    let badges = resolver.badges(for: ["origin/main", "main", "upstream/main"], isCommitHead: true, compact: true)
    #expect(badges.count == 1)
    #expect(badges[0].name == "main")
    #expect(badges[0].hasSingleRemote == false)
    #expect(badges[0].remotes.map(\.displayLabel) == ["origin", "upstream"])
    #expect(badges[0].helpText == "main (origin/main, upstream/main)")
}

@Test func compactHandlesSlashedBranchNames() {
    let branches = [
        Branch(ref: "refs/heads/feature/design-tokens", name: "feature/design-tokens", isRemote: false, upstream: "refs/remotes/origin/feature/design-tokens"),
        Branch(ref: "refs/remotes/origin/feature/design-tokens", name: "origin/feature/design-tokens", isRemote: true),
    ]
    let resolver = CommitRefResolver(branches: branches, tags: [], remotesCount: 1)

    let badges = resolver.badges(for: ["origin/feature/design-tokens", "feature/design-tokens"], isCommitHead: false, compact: true)
    #expect(badges.count == 1)
    #expect(badges[0].name == "feature/design-tokens")
    #expect(badges[0].kind == .localBranch)
    #expect(badges[0].remotes.map(\.fullName) == ["origin/feature/design-tokens"])
}

@Test func compactAggregatesDifferentlyNamedExplicitUpstream() {
    let branches = [
        Branch(ref: "refs/heads/dev", name: "dev", isRemote: false, upstream: "refs/remotes/origin/develop"),
        Branch(ref: "refs/remotes/origin/develop", name: "origin/develop", isRemote: true),
    ]
    let resolver = CommitRefResolver(branches: branches, tags: [], remotesCount: 1)

    let badges = resolver.badges(for: ["dev", "origin/develop"], isCommitHead: false, compact: true)
    #expect(badges.count == 1)
    #expect(badges[0].name == "dev")
    #expect(badges[0].remotes.count == 1)
    #expect(badges[0].remotes[0].differsFromLocalName == true)
    #expect(badges[0].remotes[0].displayLabel == "origin/develop")
}

@Test func nonCompactKeepsLocalAndRemoteBadgesSeparate() {
    let branches = [
        Branch(ref: "refs/heads/main", name: "main", isRemote: false, isCurrent: true, upstream: "refs/remotes/origin/main"),
        Branch(ref: "refs/remotes/origin/main", name: "origin/main", isRemote: true),
    ]
    let tags = [Tag(name: "v1.0.0", sha: "abc", message: "")]
    let resolver = CommitRefResolver(branches: branches, tags: tags, remotesCount: 1)

    let badges = resolver.badges(for: ["v1.0.0", "origin/main", "main"], isCommitHead: true, compact: false)
    #expect(badges.map(\.name) == ["main", "origin/main", "v1.0.0"])
    #expect(badges.map(\.kind) == [.head, .remoteBranch, .tag])
    #expect(badges.allSatisfy { $0.remotes.isEmpty })
}

@Test func detachedHeadDoesNotAbsorbRemoteBranches() {
    let branches = [
        Branch(ref: "refs/remotes/origin/main", name: "origin/main", isRemote: true),
    ]
    let resolver = CommitRefResolver(branches: branches, tags: [], remotesCount: 1)

    let badges = resolver.badges(for: ["HEAD", "origin/main"], isCommitHead: true, compact: true)
    #expect(badges.map(\.name) == ["HEAD", "origin/main"])
    #expect(badges.map(\.kind) == [.head, .remoteBranch])
}

@Test func compactBranchNamesPreferenceDefaultsToTrueAndPersists() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("prefs-compact-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: file) }

    try Data(#"{"theme":"system"}"#.utf8).write(to: file)
    let loadedDefault = PreferencesStore(fileURL: file).load()
    #expect(loadedDefault.useCompactBranchNamesInGraph == true)

    var updated = loadedDefault
    updated.useCompactBranchNamesInGraph = false
    try PreferencesStore(fileURL: file).save(updated)
    #expect(PreferencesStore(fileURL: file).load().useCompactBranchNamesInGraph == false)
}

@Test func resolvesHostingProviderForAggregatedAndStandaloneRemoteRefs() {
    let branches = [
        Branch(ref: "refs/heads/main", name: "main", isRemote: false, isCurrent: true, upstream: "refs/remotes/origin/main"),
        Branch(ref: "refs/remotes/origin/main", name: "origin/main", isRemote: true),
        Branch(ref: "refs/remotes/azure/main", name: "azure/main", isRemote: true),
        Branch(ref: "refs/remotes/gitlab/release", name: "gitlab/release", isRemote: true),
        Branch(ref: "refs/remotes/localbare/dev", name: "localbare/dev", isRemote: true),
    ]
    let remotes = [
        Remote(name: "origin", url: "git@github.com:org/repo.git"),
        Remote(name: "azure", url: "https://dev.azure.com/org/project/_git/repo"),
        Remote(name: "gitlab", url: "https://gitlab.com/org/repo.git"),
        Remote(name: "localbare", url: "/tmp/bare.git"),
    ]
    let resolver = CommitRefResolver(branches: branches, tags: [], remotes: remotes)

    let aggregated = resolver.badges(for: ["main", "origin/main", "azure/main"], isCommitHead: true, compact: true)
    #expect(aggregated.count == 1)
    #expect(aggregated[0].hasSingleRemote == false)
    #expect(aggregated[0].remotes.map(\.provider) == [.github, .azureDevOps])

    let standalone = resolver.badges(for: ["gitlab/release", "localbare/dev"], isCommitHead: false, compact: true)
    #expect(standalone.count == 2)
    #expect(standalone[0].remoteProvider == .gitlab)
    #expect(standalone[1].remoteProvider == nil)
}
