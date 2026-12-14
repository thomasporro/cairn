import Foundation
import Testing
@testable import GitCore

/// Expected orders worked out by hand from C# `CheckoutCommandPalette` + `NumericSort`.
@Test func checkoutPaletteRanksLikeCSharp() {
    let branches = [
        Branch(ref: "refs/remotes/origin/release-10", name: "origin/release-10", isRemote: true),
        Branch(ref: "refs/heads/main", name: "main", isRemote: false, isCurrent: true),
        Branch(ref: "refs/heads/release-10", name: "release-10", isRemote: false),
        Branch(ref: "refs/heads/Release-2", name: "Release-2", isRemote: false),
        Branch(ref: "refs/heads/feature/login", name: "feature/login", isRemote: false),
        Branch(ref: "refs/remotes/origin/main", name: "origin/main", isRemote: true),
    ]

    #expect(PaletteFilter.checkoutBranches(branches, filter: "").map(\.name) == [
        "feature/login", "Release-2", "release-10", "origin/main", "origin/release-10",
    ])
    #expect(PaletteFilter.checkoutBranches(branches, filter: "RELEASE").map(\.name) == [
        "Release-2", "release-10", "origin/release-10",
    ])
    #expect(PaletteFilter.checkoutBranches(branches, filter: "zzz").isEmpty)
}

@Test func numericSortMatchesCSharp() {
    #expect(NumericSort.compare("v2", "v10") < 0)
    #expect(NumericSort.compare("v10", "v9") > 0)
    #expect(NumericSort.compare("ABC", "abd") < 0)
    #expect(NumericSort.compare("a", "a1") < 0)
    #expect(NumericSort.compare("same", "SAME") == 0)
}

@Test func paletteFilterMatchesAnyKeyIgnoringCase() {
    #expect(PaletteFilter.matches("", "anything"))
    #expect(PaletteFilter.matches("PUSH", "Push…", "push"))
    #expect(PaletteFilter.matches("branch", "New Branch…", "create branch"))
    #expect(!PaletteFilter.matches("tag", "Fetch…", "fetch"))
    #expect(RevisionFileNames.parse("a.txt\nsrc/b.swift\n") == ["a.txt", "src/b.swift"])
}
