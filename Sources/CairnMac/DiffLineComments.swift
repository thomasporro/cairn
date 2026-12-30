import GitCore
import SwiftUI

/// Comments between the lines of a diff. Lines go by their `TextDiffLine.id`.
struct DiffLineComments {
    /// Lines that take a comment.
    let commentable: Set<Int>
    /// The lines of the comment being written.
    let marked: Set<Int>
    /// Lines with something below them.
    let lines: Set<Int>
    let hasTop: Bool
    let isWriting: Bool
    /// The lines one comment reaches from the first to the second.
    let reach: (Int, Int) -> Set<Int>
    let start: (Int, Int) -> Void
    /// Up to this line, from where the open comment is.
    let extend: (Int) -> Void
    /// Below a line, or above the diff for nil.
    let content: (Int?) -> AnyView

    /// Below a row, once for each of its lines.
    @ViewBuilder
    func below(_ ids: [Int?], width: CGFloat? = nil) -> some View {
        let shown = Set(ids.compactMap { $0 }).intersection(lines).sorted()
        if !shown.isEmpty {
            ForEach(shown, id: \.self) { content($0) }
                .padding(Space.sm)
                .frame(width: width, alignment: .leading)
        }
    }

    @ViewBuilder
    func top(width: CGFloat? = nil) -> some View {
        if hasTop { content(nil).padding(Space.sm).frame(width: width, alignment: .leading) }
    }
}

/// Where the lines are. A class, so that scrolling never re-renders the diff.
@MainActor
final class DiffLineFrames {
    static let space = "diffLines"
    /// The ones on screen, for self-checks.
    private(set) static weak var latest: DiffLineFrames?
    var frames: [Int: CGRect] = [:] {
        didSet { Self.latest = self }
    }

    /// The line at this height, in the same column as `id`.
    func line(at y: CGFloat, besides id: Int) -> Int? {
        guard let first = frames[id] else { return nil }
        return frames.first { $0.value.minX == first.minX && $0.value.minY <= y && y < $0.value.maxY }?.key
    }
}

extension View {
    /// The "+" over the line numbers: a click comments on the line, a drag on several, ⇧ goes on from the open comment.
    @ViewBuilder
    func commentGutter(
        _ line: TextDiffLine?, _ comments: DiffLineComments?, width: CGFloat, frames: DiffLineFrames, drag: Binding<Set<Int>>
    ) -> some View {
        if let comments, let line, comments.commentable.contains(line.id) {
            modifier(DiffCommentGutter(id: line.id, comments: comments, width: width, frames: frames, drag: drag))
        } else {
            self
        }
    }
}

private struct DiffCommentGutter: ViewModifier {
    let id: Int
    let comments: DiffLineComments
    let width: CGFloat
    let frames: DiffLineFrames
    /// The lines under a drag.
    @Binding var drag: Set<Int>
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if drag.contains(id) || (drag.isEmpty && comments.marked.contains(id)) { Surface.refFill.allowsHitTesting(false) }
            }
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(.clear)
                    .frame(width: width)
                    .overlay(alignment: .leading) {
                        if isHovered, drag.isEmpty {
                            Image(systemName: "plus.square.fill")
                                .font(.scaled(.body))
                                .foregroundStyle(Palette.accent)
                                .padding(.leading, Space.xs)
                        }
                    }
                    .contentShape(Rectangle())
                    .help("Comment on this line, or drag over several")
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named(DiffLineFrames.space))
                            .onChanged { drag = comments.reach(id, frames.line(at: $0.location.y, besides: id) ?? id) }
                            .onEnded { value in
                                let last = frames.line(at: value.location.y, besides: id) ?? id
                                drag = []
                                if last == id, NSEvent.modifierFlags.contains(.shift) { comments.extend(id) } else { comments.start(id, last) }
                            }
                    )
                    .accessibilityHidden(true)
            }
            .onHover { isHovered = $0 }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(DiffLineFrames.space)) } action: { frames.frames[id] = $0 }
            .onDisappear { frames.frames[id] = nil }
            .accessibilityAction(named: "Comment on Line") { comments.start(id, id) }
    }
}
