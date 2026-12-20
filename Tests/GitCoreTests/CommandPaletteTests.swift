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

@Test func compareTagsSortNumericallyAndFilter() {
    let tags = [Tag(name: "v10", sha: "a"), Tag(name: "v2", sha: "b"), Tag(name: "beta", sha: "c")]
    #expect(PaletteFilter.compareTags(tags, filter: "").map(\.name) == ["beta", "v2", "v10"])
    #expect(PaletteFilter.compareTags(tags, filter: "V1").map(\.name) == ["v10"])
}

@Test func fuzzyMatchFindsLettersInOrderAndRanksLikeVSCode() {
    let files = ["Sources/Tokens.swift", "Sources/AppConfig.swift", "Sources/DiffFormatting.swift", "README.md"]
    #expect(PaletteFilter.ranked(files, filter: "dfs") { [$0] }.first == "Sources/DiffFormatting.swift")
    #expect(PaletteFilter.ranked(files, filter: "tok") { [$0] } == ["Sources/Tokens.swift"])
    #expect(PaletteFilter.ranked(files, filter: "app cfg") { [$0] } == ["Sources/AppConfig.swift"])
    #expect(PaletteFilter.ranked(files, filter: "xyz") { [$0] }.isEmpty)
    #expect(PaletteFilter.ranked(files, filter: "") { [$0] } == files)
    // A run at a word start beats letters spread out.
    #expect(PaletteFilter.ranked(["New Branch…", "Recover Lost Work…"], filter: "nb") { [$0] } == ["New Branch…"])
    #expect(PaletteFilter.ranked(["Search Commits…", "Cleanup (GC)…"], filter: "c") { [$0] }.first == "Cleanup (GC)…")
    #expect(PaletteFilter.fuzzyMatch("cfg", "AppConfig.swift")?.positions == [3, 6, 8])
    #expect(PaletteFilter.fuzzyMatch("fig", "AppConfig.swift")?.positions == [6, 7, 8])
    // Letters apart must begin at a word start.
    #expect(PaletteFilter.fuzzyMatch("blame", "/Users/me/Library/Developer/Cairn/demo-changes") == nil)
    #expect(PaletteFilter.fuzzyMatch("bm", "apps/bper_app/ic_launcher_monochrome.png") != nil)
    // Text that is not ASCII takes the slower path with the same rules.
    #expect(PaletteFilter.fuzzyMatch("cafe", "Café.swift") == nil)
    #expect(PaletteFilter.fuzzyMatch("CAFÉ", "notes/café_menu.md")?.positions == [6, 7, 8, 9])
    #expect(PaletteFilter.fuzzyMatch("äb", "Ärger/Bau")?.positions == [0, 6])
}

@Test func bestSectionComesFirstAndKeepsItsRowsTogether() {
    // Rows arrive ranked within their section, as the palette builds them.
    let rows = [("Tabs", "blame-tools"), ("Actions", "Blame…"), ("Actions", "Recover Lost Work…"),
                ("Open File", "apps/bper_app/ic_launcher_monochrome.png")]
    let order = PaletteFilter.bestSectionFirst(rows, filter: "bla", section: \.0) { [$0.1] }.map(\.1)
    #expect(order == ["Blame…", "Recover Lost Work…", "blame-tools", "apps/bper_app/ic_launcher_monochrome.png"])
    #expect(PaletteFilter.bestSectionFirst(rows, filter: "", section: \.0) { [$0.1] }.map(\.1) == rows.map(\.1))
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
