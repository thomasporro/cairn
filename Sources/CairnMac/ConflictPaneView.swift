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
    @ObservationIgnored var leader: ConflictPane?
    /// Part of the content on screen. The panes are equally high, so one value does for all.
    @ObservationIgnored var visible: ClosedRange<CGFloat> = 0...0

    func follow(_ pane: ConflictPane, to offset: CGPoint) {
        guard pane == leader else { return }
        for other in ConflictPane.allCases where other != pane {
            positions[other]?.scrollTo(point: offset)
        }
    }

    /// Scrolls to a row only when it is not on screen yet.
    func reveal(row: Int, rowHeight: CGFloat) {
        let top = CGFloat(row) * rowHeight
        if top < visible.lowerBound || top + rowHeight > visible.upperBound { jump(toRow: row, rowHeight: rowHeight) }
    }

    func jump(toRow row: Int, rowHeight: CGFloat) {
        leader = nil
        // One row of context above the conflict.
        let point = CGPoint(x: 0, y: CGFloat(max(0, row - 1)) * rowHeight)
        for pane in ConflictPane.allCases { positions[pane]?.scrollTo(point: point) }
    }
}

struct ConflictPaneView: View {
    let pane: ConflictPane
    let title: String
    let rows: [ConflictRow]
    let textWidth: CGFloat
    let resolutions: [ConflictResolution?]
    let current: Int
    let scroll: ConflictScroll
    let lineCount: (ConflictSide, Int) -> Int
    let resolve: (Int, ConflictResolution?) -> Void

    static var measuringFont: NSFont {
        let settings = AppSettings.shared.value
        let size = CGFloat(settings.editorFontSize)
        return NSFont(name: settings.monospaceFontFamily, size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    static var rowHeight: CGFloat {
        let font = measuringFont
        return max(Layout.conflictRowMinHeight, ceil(font.ascender - font.descender + font.leading) + 2)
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

    var body: some View {
        let height = Self.rowHeight
        GeometryReader { geo in
            let width = (geo.size.width - Self.scrollerWidth).rounded(.down)
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        Group {
                            if let conflict = row.conflict, row.isHeader {
                                header(conflict)
                                    .frame(width: width, alignment: .leading)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                                    .background(headerFill(conflict))
                            } else {
                                line(row)
                            }
                        }
                        .frame(height: height)
                        .overlay(alignment: .leading) {
                            if row.conflict == current {
                                Palette.accent.frame(width: Space.xs).accessibilityHidden(true)
                            }
                        }
                    }
                }
                .frame(
                    width: max(width, numberWidth + textWidth + Space.xl),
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
            Spacer(minLength: Space.sm)
            switch pane {
            case .mine:
                Button("Use Mine") { resolve(conflict, .mine) }
                    .disabled(resolution == .mine)
                    .help("Keep only the lines from Mine (⌥⌘←)")
            case .theirs:
                Button("Use Theirs") { resolve(conflict, .theirs) }
                    .disabled(resolution == .theirs)
                    .help("Keep only the lines from Theirs (⌥⌘→)")
            case .result:
                if resolution != nil {
                    Button("Undo") { resolve(conflict, nil) }
                        .help("Take back the choice for this conflict (⌘Z)")
                }
                Menu("Use Both") {
                    Button("Mine First") { resolve(conflict, .bothMineFirst) }
                    Button("Theirs First") { resolve(conflict, .bothTheirsFirst) }
                }
                .fixedSize()
                .help("Keep the lines from both sides, one after the other")
            }
        }
        .font(.caption)
        .lineLimit(1)
        .controlSize(.mini)
        .buttonStyle(.glass)
        .padding(.leading, Space.md)
        .padding(.trailing, Space.lg)
        .accessibilityElement(children: .contain)
    }

    private func summary(_ conflict: Int) -> String {
        switch pane {
        case .mine: lines(lineCount(.mine, conflict))
        case .theirs: lines(lineCount(.theirs, conflict))
        case .result:
            switch resolutions[conflict] {
            case nil: "Unresolved"
            case .mine: "Mine"
            case .theirs: "Theirs"
            case .bothMineFirst: "Mine, then Theirs"
            case .bothTheirsFirst: "Theirs, then Mine"
            }
        }
    }

    private func lines(_ count: Int) -> String {
        count == 0 ? "No lines on this side" : count == 1 ? "1 line" : "\(count) lines"
    }
}
