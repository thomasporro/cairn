import Testing
@testable import GitCore

@Test func stagingDragPayloadRoundTripsAndRejectsArbitraryStrings() {
    let unstaged = StagingDragPayload(fromStaged: false, ids: ["a.swift", "dir/b.swift"])
    #expect(StagingDragPayload.decode(unstaged.encode()) == unstaged)

    let staged = StagingDragPayload(fromStaged: true, ids: ["README.md"])
    #expect(StagingDragPayload.decode(staged.encode()) == staged)

    #expect(StagingDragPayload.decode("plain text") == nil)
    #expect(StagingDragPayload.decode("sourcegit-staged\n") == nil)
}
