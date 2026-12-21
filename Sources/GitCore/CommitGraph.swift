import Foundation

/// A point in CommitGraph coordinates (x in points, y in row units where row i is centered at i + 0.5).
public struct GraphPoint: Hashable, Sendable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public struct CommitGraphPath: Equatable, Sendable {
    public let points: [GraphPoint]
    public let color: Int
    public let isHighlighted: Bool

    public init(points: [GraphPoint], color: Int, isHighlighted: Bool) {
        self.points = points
        self.color = color
        self.isHighlighted = isHighlighted
    }
}

public struct CommitGraphLink: Equatable, Sendable {
    public let start: GraphPoint
    public let control: GraphPoint
    public let end: GraphPoint
    public let color: Int
    public let isHighlighted: Bool

    public init(start: GraphPoint, control: GraphPoint, end: GraphPoint, color: Int, isHighlighted: Bool) {
        self.start = start
        self.control = control
        self.end = end
        self.color = color
        self.isHighlighted = isHighlighted
    }
}

public enum CommitGraphDotType: Equatable, Sendable {
    case `default`
    case head
    case merge
}

public struct CommitGraphDot: Equatable, Sendable {
    public let type: CommitGraphDotType
    public let center: GraphPoint
    public let color: Int
    public let isHighlighted: Bool

    public init(type: CommitGraphDotType, center: GraphPoint, color: Int, isHighlighted: Bool) {
        self.type = type
        self.center = center
        self.color = color
        self.isHighlighted = isHighlighted
    }
}

public struct CommitGraphRowLayout: Equatable, Sendable {
    public let color: Int
    public let leftMargin: Double
    public let isHighlighted: Bool

    public init(color: Int, leftMargin: Double, isHighlighted: Bool) {
        self.color = color
        self.leftMargin = leftMargin
        self.isHighlighted = isHighlighted
    }
}

public enum CommitGraphHighlighting: Int, Hashable, Sendable, CaseIterable {
    case all = 0
    case currentBranchOnly
    case currentBranchAndSelectedCommits

    public var title: String {
        switch self {
        case .currentBranchAndSelectedCommits: "Current Branch & Selected"
        case .currentBranchOnly: "Current Branch Only"
        case .all: "All Commits"
        }
    }
}

/// Commit graph layout engine, ported from `../sourcegit/src/Models/CommitGraph.cs`.
/// A class because every History row holds it: SwiftUI compares a struct's arrays element by element for each row.
public final class CommitGraph: Sendable {
    public static let defaultPenCount = 10
    public static let unitWidth: Double = 16
    public static let halfWidth: Double = 8

    public let paths: [CommitGraphPath]
    public let links: [CommitGraphLink]
    public let dots: [CommitGraphDot]
    public let rowLayouts: [CommitGraphRowLayout]
    public let maxWidth: Double

    /// Pre-indexed path & link indices touching each row for O(active lanes) visible-row drawing.
    private let pathIndicesByRow: [[Int]]
    private let linkIndicesByRow: [[Int]]

    private init(
        paths: [CommitGraphPath],
        links: [CommitGraphLink],
        dots: [CommitGraphDot],
        rowLayouts: [CommitGraphRowLayout],
        maxWidth: Double,
        pathIndicesByRow: [[Int]],
        linkIndicesByRow: [[Int]]
    ) {
        self.paths = paths
        self.links = links
        self.dots = dots
        self.rowLayouts = rowLayouts
        self.maxWidth = maxWidth
        self.pathIndicesByRow = pathIndicesByRow
        self.linkIndicesByRow = linkIndicesByRow
    }

    public static let empty = CommitGraph(
        paths: [],
        links: [],
        dots: [],
        rowLayouts: [],
        maxWidth: 0,
        pathIndicesByRow: [],
        linkIndicesByRow: []
    )

    public func pathIndices(forRow row: Int) -> [Int] {
        guard row >= 0 && row < pathIndicesByRow.count else { return [] }
        return pathIndicesByRow[row]
    }

    public func linkIndices(forRow row: Int) -> [Int] {
        guard row >= 0 && row < linkIndicesByRow.count else { return [] }
        return linkIndicesByRow[row]
    }

    /// Binary search for the first point index in a monotonically increasing y-sorted `points` array
    /// whose `y >= minY`. Used by row renderers to jump straight to visible segments in O(log P).
    public static func firstPointIndex(in points: [GraphPoint], minY: Double) -> Int {
        var lo = 0
        var hi = points.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if points[mid].y < minY {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return lo
    }

    public static func generate(
        commits: [Commit],
        firstParentOnly: Bool = false,
        highlighting: CommitGraphHighlighting = .currentBranchOnly,
        highlightExtraCommits: Set<String> = [],
        penCount: Int = CommitGraph.defaultPenCount
    ) -> CommitGraph {
        guard !commits.isEmpty else { return .empty }

        let unitWidth = Self.unitWidth
        let halfWidth = Self.halfWidth
        let unitHeight: Double = 1
        let halfHeight: Double = 0.5
        let defHighlighting = highlighting == .all
        var extraCommits = highlightExtraCommits

        var pathBuilders: [PathBuilder] = []
        var links: [CommitGraphLink] = []
        var dots: [CommitGraphDot] = []
        var rowLayouts: [CommitGraphRowLayout] = []
        dots.reserveCapacity(commits.count)
        rowLayouts.reserveCapacity(commits.count)

        var unsolved: [PathHelper] = []
        var hasEnded = false
        var offsetY = -halfHeight
        var colorPicker = ColorPicker(penCount: max(1, penCount))
        var maxWidth: Double = 0

        for commit in commits {
            var major: PathHelper?
            offsetY += unitHeight

            var offsetX = 4.0 - halfWidth
            let maxOffsetOld = unsolved.last?.lastX ?? (offsetX + unitWidth)
            var isHighlighted = defHighlighting

            for l in unsolved {
                if l.next == commit.sha {
                    if major == nil {
                        offsetX += unitWidth
                        major = l
                        isHighlighted = l.isHighlighted

                        if let firstParent = commit.parents.first {
                            l.next = firstParent
                            l.goto(x: offsetX, y: offsetY, halfHeight: halfHeight)
                        } else {
                            l.end(x: offsetX, y: offsetY, halfHeight: halfHeight)
                            l.isEnded = true
                            hasEnded = true
                        }
                    } else {
                        l.end(x: major!.lastX, y: offsetY, halfHeight: halfHeight)
                        l.isEnded = true
                        hasEnded = true

                        if !isHighlighted && l.isHighlighted {
                            isHighlighted = true
                        }
                    }
                } else {
                    offsetX += unitWidth
                    l.pass(x: offsetX, y: offsetY, halfHeight: halfHeight)
                }
            }

            if hasEnded {
                for l in unsolved where l.isEnded {
                    colorPicker.recycle(l.path.color)
                }
                unsolved.removeAll(where: \.isEnded)
                hasEnded = false
            }

            if !isHighlighted {
                switch highlighting {
                case .all:
                    break
                case .currentBranchOnly:
                    isHighlighted = commit.isMerged
                case .currentBranchAndSelectedCommits:
                    if commit.isMerged {
                        isHighlighted = true
                    } else if extraCommits.remove(commit.sha) != nil {
                        isHighlighted = true
                        if let firstParent = commit.parents.first {
                            extraCommits.insert(firstParent)
                        }
                    }
                }
            }

            if major == nil {
                offsetX += unitWidth
                if let firstParent = commit.parents.first {
                    let helper = PathHelper(
                        next: firstParent,
                        isHighlighted: isHighlighted,
                        color: colorPicker.next(),
                        start: GraphPoint(x: offsetX, y: offsetY)
                    )
                    major = helper
                    unsolved.append(helper)
                    pathBuilders.append(helper.path)
                }
            } else if let major, isHighlighted && !major.isHighlighted && !commit.parents.isEmpty {
                major.highlight()
                pathBuilders.append(major.path)
            }

            let position = GraphPoint(x: major?.lastX ?? offsetX, y: offsetY)
            let dotColor = major?.path.color ?? 0
            let dotType: CommitGraphDotType
            if commit.isCurrentHead {
                dotType = .head
            } else if commit.parents.count > 1 {
                dotType = .merge
            } else {
                dotType = .default
            }
            dots.append(CommitGraphDot(type: dotType, center: position, color: dotColor, isHighlighted: isHighlighted))

            if !firstParentOnly && commit.parents.count > 1 {
                for parentHash in commit.parents.dropFirst() {
                    if let parent = unsolved.first(where: { $0.next == parentHash }) {
                        if isHighlighted && !parent.isHighlighted {
                            parent.goto(x: parent.lastX, y: offsetY + halfHeight, halfHeight: halfHeight)
                            parent.highlight()
                            pathBuilders.append(parent.path)
                        }
                        links.append(CommitGraphLink(
                            start: position,
                            control: GraphPoint(x: parent.lastX, y: position.y),
                            end: GraphPoint(x: parent.lastX, y: offsetY + halfHeight),
                            color: parent.path.color,
                            isHighlighted: isHighlighted
                        ))
                    } else {
                        offsetX += unitWidth
                        let helper = PathHelper(
                            next: parentHash,
                            isHighlighted: isHighlighted,
                            color: colorPicker.next(),
                            start: position,
                            to: GraphPoint(x: offsetX, y: position.y + halfHeight)
                        )
                        unsolved.append(helper)
                        pathBuilders.append(helper.path)
                    }
                }
            }

            let leftMargin = max(offsetX, maxOffsetOld) + halfWidth + 4
            if leftMargin > maxWidth {
                maxWidth = leftMargin
            }
            rowLayouts.append(CommitGraphRowLayout(color: dotColor, leftMargin: leftMargin, isHighlighted: isHighlighted))
        }

        // Deal with curves that haven't ended yet.
        let endY = (Double(commits.count) - 0.5) * unitHeight
        for (i, helper) in unsolved.enumerated() {
            if helper.path.points.count == 1 && abs(helper.path.points[0].y - endY) < 0.0001 {
                continue
            }
            helper.end(x: (Double(i) + 0.5) * unitWidth + 4, y: endY + halfHeight, halfHeight: halfHeight)
        }
        unsolved.removeAll()

        let paths = pathBuilders.map {
            CommitGraphPath(points: $0.points, color: $0.color, isHighlighted: $0.isHighlighted)
        }

        // Pre-bucket path & link indices per row so drawing row i is O(active lanes in row i).
        let rowCount = commits.count
        var pathBuckets = Array(repeating: [Int](), count: rowCount)
        for (idx, path) in paths.enumerated() {
            guard let firstY = path.points.first?.y, let lastY = path.points.last?.y else { continue }
            let startRow = max(0, Int(floor(firstY)))
            let endRow = min(rowCount - 1, Int(ceil(lastY)))
            if startRow <= endRow {
                for r in startRow...endRow {
                    pathBuckets[r].append(idx)
                }
            }
        }

        var linkBuckets = Array(repeating: [Int](), count: rowCount)
        for (idx, link) in links.enumerated() {
            let startRow = max(0, Int(floor(min(link.start.y, link.end.y))))
            let endRow = min(rowCount - 1, Int(ceil(max(link.start.y, link.end.y))))
            if startRow <= endRow {
                for r in startRow...endRow {
                    linkBuckets[r].append(idx)
                }
            }
        }

        return CommitGraph(
            paths: paths,
            links: links,
            dots: dots,
            rowLayouts: rowLayouts,
            maxWidth: maxWidth,
            pathIndicesByRow: pathBuckets,
            linkIndicesByRow: linkBuckets
        )
    }
}

private struct ColorPicker {
    private let penCount: Int
    private var queue: [Int] = []

    init(penCount: Int) {
        self.penCount = penCount
    }

    mutating func next() -> Int {
        if queue.isEmpty {
            queue.reserveCapacity(penCount)
            for i in 0..<penCount {
                queue.append(i)
            }
        }
        return queue.removeFirst()
    }

    mutating func recycle(_ idx: Int) {
        if !queue.contains(idx) {
            queue.append(idx)
        }
    }
}

private final class PathBuilder {
    var points: [GraphPoint] = []
    let color: Int
    let isHighlighted: Bool

    init(color: Int, isHighlighted: Bool) {
        self.color = color
        self.isHighlighted = isHighlighted
    }
}

private final class PathHelper {
    var path: PathBuilder
    var next: String
    var isEnded = false
    private(set) var lastX: Double
    private var lastY: Double
    private var endY: Double = 0

    var isHighlighted: Bool { path.isHighlighted }

    init(next: String, isHighlighted: Bool, color: Int, start: GraphPoint) {
        self.next = next
        self.lastX = start.x
        self.lastY = start.y
        self.path = PathBuilder(color: color, isHighlighted: isHighlighted)
        self.path.points.append(start)
    }

    init(next: String, isHighlighted: Bool, color: Int, start: GraphPoint, to: GraphPoint) {
        self.next = next
        self.lastX = to.x
        self.lastY = to.y
        self.path = PathBuilder(color: color, isHighlighted: isHighlighted)
        self.path.points.append(start)
        self.path.points.append(to)
    }

    func pass(x: Double, y: Double, halfHeight: Double) {
        var newY = y
        if x > lastX {
            add(x: lastX, y: lastY)
            add(x: x, y: newY - halfHeight)
        } else if x < lastX {
            add(x: lastX, y: newY - halfHeight)
            newY += halfHeight
            add(x: x, y: newY)
        }
        lastX = x
        lastY = newY
    }

    func goto(x: Double, y: Double, halfHeight: Double) {
        if x > lastX {
            add(x: lastX, y: lastY)
            add(x: x, y: y - halfHeight)
        } else if x < lastX {
            var minY = y - halfHeight
            if minY > lastY {
                minY -= halfHeight
            }
            add(x: lastX, y: minY)
            add(x: x, y: y)
        }
        lastX = x
        lastY = y
    }

    func end(x: Double, y: Double, halfHeight: Double) {
        if x > lastX {
            add(x: lastX, y: lastY)
            add(x: x, y: y - halfHeight)
        } else if x < lastX {
            add(x: lastX, y: y - halfHeight)
        }
        add(x: x, y: y)
        lastX = x
        lastY = y
    }

    /// Ends the current unhighlighted path at `(lastX, lastY)` and begins a new highlighted path
    /// from the same point (mirrors SourceGit's `PathHelper.Highlight()`).
    func highlight() {
        let color = path.color
        add(x: lastX, y: lastY)
        path = PathBuilder(color: color, isHighlighted: true)
        path.points.append(GraphPoint(x: lastX, y: lastY))
        endY = 0
    }

    private func add(x: Double, y: Double) {
        if endY < y {
            path.points.append(GraphPoint(x: x, y: y))
            endY = y
        }
    }
}
