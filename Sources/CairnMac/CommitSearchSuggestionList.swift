import GitCore
import SwiftUI

/// Authors or file paths that complete the commit search query.
struct CommitSearchSuggestionList: View {
    let suggestions: [CommitSearchSuggestion]
    let highlighted: CommitSearchSuggestion.ID?
    let onPick: (CommitSearchSuggestion) -> Void
    @State private var hovered: CommitSearchSuggestion.ID?

    private var listHeight: CGFloat {
        CGFloat(min(suggestions.count, 7)) * Layout.searchSuggestionRow + Space.xs * 2
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(suggestions) { suggestion in
                        row(suggestion)
                    }
                }
                .padding(Space.xs)
            }
            .frame(height: listHeight)
            .onChange(of: highlighted) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Suggestions")
    }

    private func row(_ suggestion: CommitSearchSuggestion) -> some View {
        let isHighlighted = suggestion.id == highlighted
        return Button {
            onPick(suggestion)
        } label: {
            HStack(spacing: Space.sm) {
                Text(suggestion.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(1)
                if !suggestion.detail.isEmpty {
                    Text(suggestion.detail)
                        .font(.scaled(.caption))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            .font(.scaled(.callout))
            .padding(.horizontal, Space.sm)
            .frame(height: Layout.searchSuggestionRow)
            .background(
                isHighlighted ? Surface.selectionFill : hovered == suggestion.id ? Surface.controlHoverFill : Color.clear,
                in: RoundedRectangle(cornerRadius: Radius.badge, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(suggestion.query)
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
        .onHover { hovered = $0 ? suggestion.id : nil }
    }
}
