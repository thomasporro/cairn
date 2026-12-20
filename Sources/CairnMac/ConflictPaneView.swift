import AppKit
import GitCore
import SwiftUI

enum ConflictPane: Hashable, CaseIterable {
    case mine
    case theirs
    case result
}

/// Keeps the three panes of the conflict editor at the same place. Only the pane under the pointer, or the
/// one being scrolled, leads: the Result pane is wider, so following every pane would pull them back and forth.
@MainActor @Observable
final class ConflictScroll {
    var positions: [ConflictPane: ScrollPosition] = Dictionary(
        uniqueKeysWithValues: ConflictPane.allCases.map { ($0, ScrollPosition()) }
    )
    @ObservationIgnored var leader: ConflictPane? {
        didSet { if leader != nil { opening = nil } }
    }
    /// Where a newly loaded file opens. A pane drops a jump made before its first layout, so it asks again then.
    @ObservationIgnored private var opening: CGPoint?
    /// Part of the content on screen. The panes are equally high, so one value does for all.
    @ObservationIgnored var visible: ClosedRange<CGFloat> = 0...0

    func follow(_ pane: ConflictPane, to offset: CGPoint) {
        guard pane == leader else { return }
        for other in ConflictPane.allCases where other != pane {
            positions[other]?.scrollTo(point: offset)
        }
    }

    func open(atRow row: Int, in rows: [ConflictRow]) {
        jump(toRow: row, in: rows)
        opening = point(forRow: row, in: rows)
    }

    func didLayOut(_ pane: ConflictPane) {
        if let opening { positions[pane]?.scrollTo(point: opening) }
    }

    /// One row of context above the conflict.
    private func point(forRow row: Int, in rows: [ConflictRow]) -> CGPoint {
        CGPoint(x: 0, y: ConflictPaneView.top(ofRow: max(0, row - 1), in: rows))
    }

    /// Scrolls to a row only when it is not on screen yet.
    func reveal(row: Int, in rows: [ConflictRow]) {
        opening = nil
        let top = ConflictPaneView.top(ofRow: row, in: rows)
        if top < visible.lowerBound || top + ConflictPaneView.headerHeight > visible.upperBound { jump(toRow: row, in: rows) }
    }

    func jump(toRow row: Int, in rows: [ConflictRow]) {
        leader = nil
        opening = nil
        let point = point(forRow: row, in: rows)
        for pane in ConflictPane.allCases { positions[pane]?.scrollTo(point: point) }
    }
}

struct ConflictPaneView: View {
    let pane: ConflictPane
    let title: String
    let names: ConflictSideNames
    let rows: [ConflictRow]
    let textWidth: CGFloat
    let resolutions: [ConflictResolution?]
    let current: Int
    let scroll: ConflictScroll
    let lineCount: (ConflictSide, Int) -> Int
    let pickedCount: (ConflictSide, Int) -> Int
    let resolve: (Int, ConflictResolution?) -> Void
    let toggle: (Int, ConflictSide, Int) -> Void

    static var measuringFont: NSFont {
        let settings = AppSettings.shared.value
        let size = Zoom.pt(CGFloat(settings.editorFontSize))
        return NSFont(name: settings.monospaceFontFamily, size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    static var rowHeight: CGFloat {
        let font = measuringFont
        return max(Layout.conflictRowMinHeight, ceil(font.ascender - font.descender + font.leading) + 2)
    }

    static var headerHeight: CGFloat { max(Layout.conflictHeaderHeight, rowHeight) }

    static func top(ofRow row: Int, in rows: [ConflictRow]) -> CGFloat {
        let headers = rows.prefix(row).count { $0.isHeader }
        return CGFloat(row - headers) * rowHeight + CGFloat(headers) * headerHeight
    }

    /// Scroll bars that are always shown take room from the content; the ones that fade in don't.
    private static var scrollerWidth: CGFloat {
        NSScroller.preferredScrollerStyle == .legacy
            ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
            : 0
    }

    private var numberWidth: CGFloat {
        let digits = max(3, String(rows.count).count)
        return CGFloat(digits) * Layout.diffLineNumberCharWidth + Layout.diffLineNumberPadding
    }

    private var tickWidth: CGFloat { pane == .result ? 0 : Layout.conflictTickWidth }

    var body: some View {
        let height = Self.rowHeight
        GeometryReader { geo in
            let width = (geo.size.width - Self.scrollerWidth).rounded(.down)
            ScrollView([.vertical, .horizontal]) {
                // A lazy stack guesses the height of rows it has not built, so it only gets rows of one height.
                // Otherwise jumping to a conflict in a long file misses it by hundreds of lines.
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(sections, id: \.startIndex) { section in
                        let lines = section.first?.isHeader == true ? section.dropFirst() : section
                        if let row = section.first, row.isHeader, let conflict = row.conflict {
                            header(conflict)
                                .frame(width: width, alignment: .leading)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                                .background(headerFill(conflict))
                                .frame(height: Self.headerHeight)
                                .overlay(alignment: .leading) { currentMark(row) }
                        }
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(lines) { row in
                                line(row)
                                    .frame(height: height)
                                    .overlay(alignment: .leading) { currentMark(row) }
                            }
                        }
                        .frame(height: CGFloat(lines.count) * height, alignment: .top)
                    }
                }
                .frame(
                    width: max(width, tickWidth + numberWidth + textWidth + Space.xl),
                    alignment: .topLeading
                )
                .frame(minHeight: geo.size.height, alignment: .topLeading)
            }
            .defaultScrollAnchor(.topLeading)
            .scrollPosition(Binding(
                get: { scroll.positions[pane] ?? ScrollPosition() },
                set: { scroll.positions[pane] = $0 }
            ))
            .onScrollPhaseChange { _, phase in
                if phase == .interacting || phase == .tracking { scroll.leader = pane }
            }
            .onScrollGeometryChange(for: CGSize.self, of: \.contentSize) { _, _ in scroll.didLayOut(pane) }
            .onScrollGeometryChange(for: CGRect.self, of: \.visibleRect) { _, rect in
                scroll.visible = rect.minY...max(rect.minY, rect.maxY)
                scroll.follow(pane, to: rect.origin)
            }
        }
        .onHover { if $0 { scroll.leader = pane } }
        .background(Surface.editor)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    /// The rows split before each header.
    private var sections: [ArraySlice<ConflictRow>] {
        let starts = [0] + rows.indices.filter { $0 > 0 && rows[$0].isHeader }
        return zip(starts, starts.dropFirst() + [rows.count]).map { rows[$0..<$1] }
    }

    @ViewBuilder
    private func currentMark(_ row: ConflictRow) -> some View {
        if row.conflict == current {
            Palette.accent.frame(width: Space.xs).accessibilityHidden(true)
        }
    }

    private func cell(_ row: ConflictRow) -> ConflictRow.Cell? {
        switch pane {
        case .mine: row.mine
        case .theirs: row.theirs
        case .result: row.result
        }
    }

    private func line(_ row: ConflictRow) -> some View {
        let cell = cell(row)
        return HStack(spacing: 0) {
            if pane != .result {
                // Also beside the other lines, so the code keeps its indentation.
                HStack(spacing: 0) { tick(row, cell) }
                    .frame(width: tickWidth, alignment: .trailing)
            }
            Text(cell.map { String($0.number) } ?? "")
                .frame(width: numberWidth, alignment: .trailing)
                .padding(.trailing, Space.sm)
                .foregroundStyle(.secondary)
            Text(cell?.text ?? "")
                .lineLimit(1)
                .fixedSize()
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .font(AppSettings.shared.codeFont)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(fill(row, cell))
    }

    @ViewBuilder
    private func tick(_ row: ConflictRow, _ cell: ConflictRow.Cell?) -> some View {
        if let conflict = row.conflict, let cell, let side = cell.side {
            Toggle(
                "Use line \(cell.number) of \(title): \(cell.text)",
                isOn: Binding(get: { cell.isPicked }, set: { _ in toggle(conflict, side, cell.offset) })
            )
            .zoomDrawn()
            .toggleStyle(.checkbox)
            .labelsHidden()
            .overlay {
                // The system's empty box all but vanishes on the colored lines.
                if !cell.isPicked {
                    RoundedRectangle(cornerRadius: Radius.badge, style: .continuous)
                        .strokeBorder(.secondary)
                        .allowsHitTesting(false)
                }
            }
            .help(cell.isPicked ? "Leave this line out of the result" : "Put this line in the result")
        }
    }

    private func fill(_ row: ConflictRow, _ cell: ConflictRow.Cell?) -> Color {
        switch cell?.side {
        case .mine: return Surface.conflictMineFill
        case .theirs: return Surface.conflictTheirsFill
        case nil:
            guard let conflict = row.conflict else { return .clear }
            return pane == .result && resolutions[conflict] == nil ? Surface.warningFill : Surface.diffEmptyFill
        }
    }

    private func headerFill(_ conflict: Int) -> Color {
        switch pane {
        case .mine: Surface.conflictMineFill
        case .theirs: Surface.conflictTheirsFill
        case .result: resolutions[conflict] == nil ? Surface.warningFill : Surface.diffIndicatorFill
        }
    }

    private func header(_ conflict: Int) -> some View {
        let resolution = resolutions[conflict]
        return HStack(spacing: Space.sm) {
            Text("Conflict \(conflict + 1) of \(resolutions.count)").fontWeight(.semibold)
            Text(summary(conflict)).foregroundStyle(.secondary)
            if pane == .result, case .lines = resolution {
                // One ticked line is enough to save, so say what the result goes without.
                Label("\(lines(leftOut(conflict))) left out", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(SemanticColor.warning)
                    .fixedSize()
                    .help("Lines without a checkmark are not in the result. Check them before you save.")
            }
            Spacer(minLength: Space.sm)
            switch pane {
            case .mine:
                choiceButton("Use \(names.mine)", isChosen: resolution == .mine) { resolve(conflict, .mine) }
                    .help("Keep only the lines from \(names.mine) (⌥⌘←)")
            case .theirs:
                choiceButton("Use \(names.theirs)", isChosen: resolution == .theirs) { resolve(conflict, .theirs) }
                    .help("Keep only the lines from \(names.theirs) (⌥⌘→)")
            case .result:
                if resolution != nil {
                    Button("Clear") { resolve(conflict, nil) }
                        .tint(.primary)
                        .help("Clear the choice for this conflict")
                }
                if let resolution, pickedCount(.mine, conflict) > 0, pickedCount(.theirs, conflict) > 0 {
                    Button("Swap Order") { resolve(conflict, resolution.swapped) }
                        .tint(.primary)
                        .help("Put the lines of the other side first")
                }
                Menu {
                    Button("\(names.mine) First") { resolve(conflict, .bothMineFirst) }
                    Button("\(names.theirs) First") { resolve(conflict, .bothTheirsFirst) }
                } label: { ZoomedControlLabel(title: "Use Both") }
                .fixedSize()
                .tint(.primary)
                .help("Keep the lines from both sides, one after the other")
            }
        }
        .font(.scaled(.body))
        .lineLimit(1)
        .controlSize(.regular)
        .zoomedButtonStyle(.bordered)
        .padding(.leading, Space.md)
        .padding(.trailing, Space.lg)
        .accessibilityElement(children: .contain)
    }

    /// The chosen side is filled and checked rather than disabled, so its label stays readable.
    @ViewBuilder
    private func choiceButton(_ title: String, isChosen: Bool, action: @escaping () -> Void) -> some View {
        if isChosen {
            Button(title, systemImage: "checkmark", action: action)
                .labelStyle(.titleAndIcon)
                .zoomedButtonStyle(.borderedProminent)
                .accessibilityAddTraits(.isSelected)
        } else {
            // A workspace color or accent would tint the label and wash out the button.
            Button(title, action: action).tint(.primary)
        }
    }

    private func leftOut(_ conflict: Int) -> Int {
        [ConflictSide.mine, .theirs].reduce(0) { $0 + lineCount($1, conflict) - pickedCount($1, conflict) }
    }

    private func summary(_ conflict: Int) -> String {
        switch pane {
        case .mine: lines(lineCount(.mine, conflict))
        case .theirs: lines(lineCount(.theirs, conflict))
        case .result:
            switch resolutions[conflict] {
            case nil: "Unresolved"
            case .mine: names.mine
            case .theirs: names.theirs
            case .bothMineFirst: "\(names.mine), then \(names.theirs)"
            case .bothTheirsFirst: "\(names.theirs), then \(names.mine)"
            case .lines(_, _, let theirsFirst): pickedSummary(conflict, theirsFirst: theirsFirst)
            }
        }
    }

    private func pickedSummary(_ conflict: Int, theirsFirst: Bool) -> String {
        let sides = [(ConflictSide.mine, names.mine), (.theirs, names.theirs)]
        return (theirsFirst ? sides.reversed() : sides)
            .filter { pickedCount($0.0, conflict) > 0 }
            .map { "\(pickedCount($0.0, conflict)) of \(lines(lineCount($0.0, conflict))) from \($0.1)" }
            .joined(separator: ", then ")
    }

    private func lines(_ count: Int) -> String {
        count == 0 ? "No lines on this side" : count == 1 ? "1 line" : "\(count) lines"
    }
}
