import Foundation
import Testing
@testable import GitCore

private func makeCommit(
    _ sha: String,
    parents: [String] = [],
    refs: [String] = [],
    isHead: Bool = false
) -> Commit {
    Commit(
        sha: sha,
        parents: parents,
        refs: refs,
        author: "Alex",
        email: "alex@example.com",
        date: Date(timeIntervalSince1970: 1_700_000_000),
        subject: "Commit \(sha)",
        isCurrentHead: isHead
    )
}

@Test func linearHistorySingleLaneAndHeadDot() {
    let commits = [
        makeCommit("c3", parents: ["c2"], refs: ["main"], isHead: true),
        makeCommit("c2", parents: ["c1"]),
        makeCommit("c1", parents: []),
    ]

    let graph = CommitGraph.generate(commits: commits)

    #expect(graph.dots.count == 3)
    #expect(graph.dots[0].type == .head)
    #expect(graph.dots[1].type == .default)
    #expect(graph.dots[2].type == .default)

    // Matches C# CommitGraph: unitWidth = 12, halfWidth = 6, first lane x = (4 - 6) + 12 = 10
    #expect(graph.dots[0].center == GraphPoint(x: 10, y: 0.5))
    #expect(graph.dots[1].center == GraphPoint(x: 10, y: 1.5))
    #expect(graph.dots[2].center == GraphPoint(x: 10, y: 2.5))

    #expect(graph.paths.count == 1)
    #expect(graph.paths[0].color == 0)
    #expect(graph.paths[0].points == [
        GraphPoint(x: 10, y: 0.5),
        GraphPoint(x: 10, y: 2.5),
    ])
    #expect(graph.links.isEmpty)
}

@Test func mergeAndBranchOutMatchCSharpLayout() {
    // Merge commit m1 merges feature f1 into main c2, both descending from base c1:
    // Row 0: m1 (HEAD, parents: c2, f1) -> lane 0 (x=10), forks second parent f1 to lane 1 (x=22)
    // Row 1: f1 (parents: c1)           -> lane 1 (x=22), passes c2 on lane 0 (x=10)
    // Row 2: c2 (parents: c1)           -> lane 0 (x=10), f1 still passes on lane 1 (x=22)
    // Row 3: c1 (parents: [])           -> lane 0 (x=10), second lane ends into x=10
    let commits = [
        makeCommit("m1", parents: ["c2", "f1"], refs: ["main"], isHead: true),
        makeCommit("f1", parents: ["c1"], refs: ["feature"]),
        makeCommit("c2", parents: ["c1"]),
        makeCommit("c1", parents: []),
    ]

    let graph = CommitGraph.generate(commits: commits)

    #expect(graph.dots.count == 4)
    #expect(graph.dots[0].type == .head)
    #expect(graph.dots[0].center == GraphPoint(x: 10, y: 0.5))
    #expect(graph.dots[1].center == GraphPoint(x: 22, y: 1.5))
    #expect(graph.dots[2].center == GraphPoint(x: 10, y: 2.5))
    #expect(graph.dots[3].center == GraphPoint(x: 10, y: 3.5))

    // Two paths: lane 0 (color 0) and lane 1 (color 1)
    #expect(graph.paths.count == 2)
    #expect(graph.paths[0].color == 0)
    #expect(graph.paths[1].color == 1)

    // Lane 1 starts at merge commit (10, 0.5), moves to (22, 1.0), and rejoins lane 0 at c1 (10, 3.5)
    #expect(graph.paths[1].points.first == GraphPoint(x: 10, y: 0.5))
    #expect(graph.paths[1].points[1] == GraphPoint(x: 22, y: 1.0))
    #expect(graph.paths[1].points.last == GraphPoint(x: 10, y: 3.5))

    // Left margins match C#: max(offsetX, maxOffsetOld) + halfWidth(6) + 2
    #expect(graph.rowLayouts[0].leftMargin == 30)
    #expect(graph.rowLayouts[3].leftMargin == 30)
}

@Test func nonHeadMergeGetsMergeDotTypeAndLinkWhenParentAlreadyActive() {
    // Row 0: tip (HEAD, parents: m1)
    // Row 1: b2 (parents: c2) -> starts lane 1 expecting c2
    // Row 2: m1 (parents: c1, c2) -> merge commit; second parent c2 is already expected on lane 1 -> creates a Link
    // Row 3: c2 (parents: c1)
    // Row 4: c1 (parents: [])
    let commits = [
        makeCommit("tip", parents: ["m1"], isHead: true),
        makeCommit("b2", parents: ["c2"]),
        makeCommit("m1", parents: ["c1", "c2"]),
        makeCommit("c2", parents: ["c1"]),
        makeCommit("c1", parents: []),
    ]

    let graph = CommitGraph.generate(commits: commits)

    #expect(graph.dots[2].type == .merge)
    #expect(graph.links.count == 1)
    #expect(graph.links[0].start == GraphPoint(x: 10, y: 2.5))
    #expect(graph.links[0].end == GraphPoint(x: 22, y: 3.0))
    #expect(graph.links[0].control == GraphPoint(x: 22, y: 2.5))
}

@Test func logParserMarksCurrentHeadCommit() {
    let raw = [
        "aaa\0bbb\0HEAD -> refs/heads/main, refs/remotes/origin/main\0Alex\0a@b.com\01700000000\0Head commit",
        "bbb\0\0refs/tags/v1.0\0Alex\0a@b.com\01699999900\0Initial",
    ].joined(separator: "\n")

    let parsed = Log.parse(raw)
    #expect(parsed.count == 2)
    #expect(parsed[0].isCurrentHead == true)
    #expect(parsed[1].isCurrentHead == false)
}

@Test func twoThousandCommitsGenerateQuicklyAndBucketPerRow() {
    var commits: [Commit] = []
    commits.reserveCapacity(2000)
    for i in (0..<2000).reversed() {
        let parents = i > 0 ? ["sha\(i - 1)"] : []
        commits.append(makeCommit("sha\(i)", parents: parents, isHead: i == 1999))
    }

    let graph = CommitGraph.generate(commits: commits)
    #expect(graph.dots.count == 2000)
    #expect(graph.pathIndices(forRow: 0).count == 1)
    #expect(graph.pathIndices(forRow: 1999).count == 1)
}
