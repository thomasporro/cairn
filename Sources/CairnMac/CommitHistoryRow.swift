import GitCore
import SwiftUI

struct CommitSearchHighlight {
    let query: String
    let mode: CommitSearchMode
    let caseSensitive: Bool
    let useRegex: Bool

    func highlighted(_ text: String, for targetMode: CommitSearchMode) -> AttributedString {
        var attributed = AttributedString(text)
        guard mode == targetMode, !query.isEmpty else { return attributed }

        let terms: [String]
        if mode == .message && !useRegex {
            terms = query.split(whereSeparator: \.isWhitespace).map(String.init).filter { !$0.isEmpty }
        } else if mode == .author, !useRegex, let email = query.range(of: " <") {
            // A picked author is "Name <email>"; the row shows the name only.
            terms = [String(query[..<email.lowerBound])]
        } else {
            terms = [query]
        }

        let options: String.CompareOptions = {
            var opts: String.CompareOptions = []
            if !caseSensitive { opts.insert(.caseInsensitive) }
            if useRegex && mode != .sha { opts.insert(.regularExpression) }
            return opts
        }()

        for term in terms {
            var searchRange = text.startIndex..<text.endIndex
            while let range = text.range(of: term, options: options, range: searchRange) {
                guard !range.isEmpty else { break }
                if let attrRange = Range(range, in: attributed) {
                    attributed[attrRange].backgroundColor = Surface.searchHighlightFill
                }
                searchRange = range.upperBound..<text.endIndex
            }
        }
        return attributed
    }
}

struct CommitHistoryRow: View {
    private static let dateStyle: Date.FormatStyle = .dateTime.year().month().day().hour().minute()

    private static let maxVisibleBadges = 3

    let commit: Commit
    let index: Int
    let graph: CommitGraph
    let isGraphHighlightingActive: Bool
    let classifier: CommitRefResolver
    let useCompactBranchNames: Bool
    let isSelected: Bool
    /// The row above or below is selected too, so they share one rectangle.
    let joinsAbove: Bool
    let joinsBelow: Bool
    let isSearchActive: Bool
    let isSearchMatch: Bool
    let searchHighlight: CommitSearchHighlight?
    let badgeActionHint: (CommitRefBadge) -> String?
    let onDoubleClickBadge: (CommitRefBadge) -> Void
    @Binding var showsAllRefs: Bool

    private var rowLayout: CommitGraphRowLayout? {
        index < graph.rowLayouts.count ? graph.rowLayouts[index] : nil
    }

    private var isHighlighted: Bool {
        rowLayout?.isHighlighted ?? commit.isMerged
    }

    /// Mirrors SourceGit (`Histories.axaml`): graph curves/dots and ref badges follow
    /// `isHighlighted` (current branch + selected commit ancestry), while row text opacity
    /// stays anchored to `commit.isMerged` (plus the actively selected row) so moving off
    /// an unmerged commit doesn't leave non-merged rows looking like active branch commits.
    private var isTextProminent: Bool {
        !isGraphHighlightingActive || commit.isMerged || isSelected
    }

    private var contentOpacity: Double {
        let base: Double = isTextProminent ? 1 : 0.65
        if isSearchActive && !isSearchMatch && !isSelected {
            return min(base, 0.42)
        }
        return base
    }

    private var badgeOpacity: Double {
        let base: Double = isHighlighted ? 1 : 0.82
        if isSearchActive && !isSearchMatch && !isSelected {
            return min(base, 0.65)
        }
        return base
    }

    private var graphSlotWidth: CGFloat {
        let margin = rowLayout.map { CGFloat($0.leftMargin) * Zoom.scale } ?? Layout.graphMinWidth
        return min(max(margin, Layout.graphMinWidth), Layout.graphMaxWidth)
    }

    var body: some View {
        HStack(spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                CommitGraphRowCanvas(
                    graph: graph,
                    rowIndex: index,
                    rowHeight: Layout.historyRowHeight,
                    clipWidth: graphSlotWidth
                )
                .frame(width: graphSlotWidth, height: Layout.historyRowHeight)

                refsAndSubject
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .clipped()

            HStack(spacing: Space.xs) {
                AuthorAvatarView(
                    name: commit.author,
                    email: commit.email,
                    size: Layout.avatarSize
                )
                if let searchHighlight, isSearchMatch, searchHighlight.mode == .author {
                    Text(searchHighlight.highlighted(commit.author, for: .author))
                        .fontWeight(commit.isCurrentHead ? .semibold : .regular)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else {
                    Text(commit.author)
                        .fontWeight(commit.isCurrentHead ? .semibold : .regular)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .opacity(contentOpacity)
            .frame(width: Layout.authorColumnIdeal, alignment: .leading)

            if let searchHighlight, isSearchMatch, searchHighlight.mode == .sha {
                Text(searchHighlight.highlighted(commit.shortSHA, for: .sha))
                    .font(.scaled(.callout, design: .monospaced))
                    .fontWeight(commit.isCurrentHead ? .semibold : .regular)
                    .foregroundStyle(.primary)
                    .opacity(contentOpacity)
                    .lineLimit(1)
                    .frame(width: Layout.shaColumnWidth, alignment: .leading)
            } else {
                Text(commit.shortSHA)
                    .font(.scaled(.callout, design: .monospaced))
                    .fontWeight(commit.isCurrentHead ? .semibold : .regular)
                    .foregroundStyle(.primary)
                    .opacity(contentOpacity)
                    .lineLimit(1)
                    .frame(width: Layout.shaColumnWidth, alignment: .leading)
            }

            Text(commit.date, format: Self.dateStyle)
                .font(.scaled(.callout).monospacedDigit())
                .fontWeight(commit.isCurrentHead ? .semibold : .regular)
                .foregroundStyle(.primary)
                .opacity(contentOpacity)
                .lineLimit(1)
                .frame(width: Layout.dateColumnIdeal, alignment: .trailing)
        }
        .font(.scaled(.body))
        .padding(.horizontal, Space.sm)
        .frame(height: Layout.historyRowHeight)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: Radius.badge, style: .continuous)
                    .fill(Surface.selectionFill)
                    .overlay {
                        RoundedRectangle(cornerRadius: Radius.badge, style: .continuous)
                            .strokeBorder(Surface.selectionBorder, lineWidth: 1)
                    }
                    // Pushes the rounded, stroked edge out of the row, where it is clipped.
                    .padding(.top, joinsAbove ? -Radius.badge : 0)
                    .padding(.bottom, joinsBelow ? -Radius.badge : 0)
                    .clipped()
                    .padding(.horizontal, Space.xs)
            } else if isSearchMatch {
                RoundedRectangle(cornerRadius: Radius.badge, style: .continuous)
                    .fill(Surface.searchMatchFill)
                    .padding(.horizontal, Space.xs)
            } else if commit.isCurrentHead {
                RoundedRectangle(cornerRadius: Radius.badge, style: .continuous)
                    .fill(Surface.headRowFill)
                    .overlay {
                        RoundedRectangle(cornerRadius: Radius.badge, style: .continuous)
                            .strokeBorder(Surface.headRowBorder, lineWidth: 1)
                    }
                    .padding(.horizontal, Space.xs)
            } else {
                rowBackground
            }
        }
        .overlay(alignment: .leading) {
            if commit.isCurrentHead {
                Capsule()
                    .fill(RefBadgePalette.headFill)
                    .frame(width: Layout.headRowIndicatorWidth)
                    .padding(.vertical, Space.xs)
                    .padding(.leading, Space.xs)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityDescription)
    }

    /// Shows as many refs as leave room for the subject, at most `maxVisibleBadges`, then "+N".
    @ViewBuilder
    private var refsAndSubject: some View {
        let badges = classifier.badges(
            for: commit.refs,
            isCommitHead: commit.isCurrentHead,
            compact: useCompactBranchNames
        )
        if badges.count > 1 {
            ViewThatFits(in: .horizontal) {
                ForEach((1...min(Self.maxVisibleBadges, badges.count)).reversed(), id: \.self) { shown in
                    line(badges, shown: shown)
                }
            }
        } else {
            line(badges, shown: badges.count)
        }
    }

    private func line(_ badges: [CommitRefBadge], shown: Int) -> some View {
        HStack(spacing: Space.xs) {
            ForEach(badges.prefix(shown)) { badge in
                RefBadgeView(badge: badge, actionHint: badgeActionHint(badge))
                    // Long ref names (CI branches) shrink before they can push the fixed columns.
                    .layoutPriority(1)
                    .saturation(isHighlighted ? 1 : 0.15)
                    .opacity(badgeOpacity)
                    .onTapGesture(count: 2) {
                        onDoubleClickBadge(badge)
                    }
            }
            if shown < badges.count {
                MoreRefsButton(
                    count: badges.count - shown,
                    badges: badges,
                    isSelected: isSelected,
                    showsAll: $showsAllRefs,
                    actionHint: badgeActionHint,
                    onDoubleClick: onDoubleClickBadge
                )
                .layoutPriority(2)
            }
            subject
                .fontWeight(commit.isCurrentHead ? .semibold : .regular)
                .foregroundStyle(.primary)
                .opacity(contentOpacity)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(commit.subject)
                .frame(
                    minWidth: badges.isEmpty ? 0 : Layout.commitSubjectMinWidth,
                    idealWidth: Layout.commitSubjectMinWidth,
                    maxWidth: .infinity,
                    alignment: .leading
                )
        }
    }

    private var subject: Text {
        if let searchHighlight, isSearchMatch, searchHighlight.mode == .message {
            Text(searchHighlight.highlighted(commit.subject, for: .message))
        } else {
            Text(commit.subject)
        }
    }

    private var rowBackground: Color {
        index.isMultiple(of: 2) ? .clear : Surface.diffEmptyFill
    }

    private var accessibilityDescription: String {
        var parts: [String] = []
        if commit.isCurrentHead { parts.append("HEAD") }
        if commit.isMerge { parts.append("Merge commit") }
        if !commit.refs.isEmpty {
            parts.append(commit.refs.prefix(Self.maxVisibleBadges).joined(separator: ", "))
            let more = commit.refs.count - Self.maxVisibleBadges
            if more > 0 { parts.append("and \(more.formatted()) more branches and tags") }
        }
        parts.append(commit.subject)
        parts.append(commit.author)
        return parts.joined(separator: ", ")
    }
}

/// Draws only the graph segments, merge links, and commit dot intersecting `rowIndex`.
private struct CommitGraphRowCanvas: View {
    let graph: CommitGraph
    let rowIndex: Int
    let rowHeight: CGFloat
    let clipWidth: CGFloat

    var body: some View {
        Canvas { context, size in
            // Graph geometry is in 100 % points; the scaled context draws it at the app zoom.
            let zoom = Zoom.scale
            let rowHeight = self.rowHeight / zoom
            context.scaleBy(x: zoom, y: zoom)
            let size = CGSize(width: size.width / zoom, height: size.height / zoom)
            let top = CGFloat(rowIndex) * rowHeight
            let bottom = top + rowHeight
            let stroke = StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
            let bridgeStroke = StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round)

            context.clip(to: Path(CGRect(origin: .zero, size: size)))
            context.translateBy(x: 0, y: -top)

            var punch = context
            punch.blendMode = .destinationOut

            // 1. Lane paths touching this row
            // Binary search skips straight to the first point near this row in O(log P).
            let minRowY = Double(rowIndex - 1)
            for idx in graph.pathIndices(forRow: rowIndex) {
                let line = graph.paths[idx]
                guard line.points.count >= 2 else { continue }
                let firstVisible = CommitGraph.firstPointIndex(in: line.points, minY: minRowY)
                let startIdx = max(1, firstVisible)
                guard startIdx < line.points.count else { continue }

                var path = Path()
                var last = CGPoint(x: line.points[startIdx - 1].x, y: line.points[startIdx - 1].y * rowHeight)
                var started = false

                for i in startIdx..<line.points.count {
                    let cur = CGPoint(x: line.points[i].x, y: line.points[i].y * rowHeight)
                    if cur.y < top - rowHeight {
                        last = cur
                        continue
                    }
                    if last.y > bottom + rowHeight {
                        break
                    }
                    if !started {
                        path.move(to: last)
                        started = true
                    }

                    if cur.x > last.x {
                        path.addQuadCurve(to: cur, control: CGPoint(x: cur.x, y: last.y))
                    } else if cur.x < last.x {
                        if i < line.points.count - 1 {
                            let midY = (last.y + cur.y) / 2
                            path.addCurve(
                                to: cur,
                                control1: CGPoint(x: last.x, y: midY),
                                control2: CGPoint(x: cur.x, y: midY)
                            )
                        } else {
                            path.addQuadCurve(to: cur, control: CGPoint(x: last.x, y: cur.y))
                        }
                    } else {
                        path.addLine(to: cur)
                    }
                    last = cur
                }

                if started {
                    context.stroke(path, with: .color(laneColor(line.color, highlighted: line.isHighlighted)), style: stroke)
                }
            }

            // 2. Merge links touching this row, bridged cleanly over vertical rails
            for idx in graph.linkIndices(forRow: rowIndex) {
                let link = graph.links[idx]
                let start = CGPoint(x: link.start.x, y: link.start.y * rowHeight)
                let control = CGPoint(x: link.control.x, y: link.control.y * rowHeight)
                let end = CGPoint(x: link.end.x, y: link.end.y * rowHeight)

                var path = Path()
                path.move(to: start)
                path.addQuadCurve(to: end, control: control)
                punch.stroke(path, with: .color(.black), style: bridgeStroke)
                context.stroke(path, with: .color(laneColor(link.color, highlighted: link.isHighlighted)), style: stroke)
            }

            // 3. Commit dot for this row, punched cleanly so the true row background shows through
            if rowIndex < graph.dots.count {
                let dot = graph.dots[rowIndex]
                let center = CGPoint(x: dot.center.x, y: dot.center.y * rowHeight)
                let color = laneColor(dot.color, highlighted: dot.isHighlighted)

                switch dot.type {
                case .head:
                    let halo = Path(ellipseIn: CGRect(x: center.x - 8, y: center.y - 8, width: 16, height: 16))
                    let outer = Path(ellipseIn: CGRect(x: center.x - 6, y: center.y - 6, width: 12, height: 12))
                    let inner = Path(ellipseIn: CGRect(x: center.x - 3, y: center.y - 3, width: 6, height: 6)) // grid: ok graph dot
                    punch.fill(halo, with: .color(.black))
                    context.stroke(outer, with: .color(color), lineWidth: 2)
                    context.fill(inner, with: .color(color))
                case .merge:
                    let halo = Path(ellipseIn: CGRect(x: center.x - 8, y: center.y - 8, width: 16, height: 16))
                    let outer = Path(ellipseIn: CGRect(x: center.x - 6, y: center.y - 6, width: 12, height: 12))
                    punch.fill(halo, with: .color(.black))
                    context.fill(outer, with: .color(color))
                    var plus = Path()
                    plus.move(to: CGPoint(x: center.x, y: center.y - 3))
                    plus.addLine(to: CGPoint(x: center.x, y: center.y + 3))
                    plus.move(to: CGPoint(x: center.x - 3, y: center.y))
                    plus.addLine(to: CGPoint(x: center.x + 3, y: center.y))
                    punch.stroke(plus, with: .color(.black), lineWidth: 2)
                case .default:
                    let halo = Path(ellipseIn: CGRect(x: center.x - 6, y: center.y - 6, width: 12, height: 12))
                    let circle = Path(ellipseIn: CGRect(x: center.x - 3.5, y: center.y - 3.5, width: 7, height: 7)) // grid: ok graph dot
                    punch.fill(halo, with: .color(.black))
                    context.stroke(circle, with: .color(color), lineWidth: 2)
                }
            }
        }
    }

    private func laneColor(_ index: Int, highlighted: Bool) -> Color {
        highlighted ? GraphPalette.color(at: index) : .secondary.opacity(0.52)
    }
}
