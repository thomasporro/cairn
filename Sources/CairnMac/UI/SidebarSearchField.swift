import SwiftUI

/// The search field on top of a sidebar. The system's own (`.searchable(placement: .sidebar)`) draws a
/// stretched magnifying glass in the Settings window.
struct SidebarSearchField: View {
    let prompt: String
    @Binding var text: String
    var focus: FocusState<Bool>.Binding
    /// The key that moves here, if there is one.
    let shortcut: String?
    let help: String
    let label: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isHovering = false

    var body: some View {
        let isFocused = focus.wrappedValue
        HStack(spacing: Space.sm) {
            Image(systemName: "magnifyingglass")
                .font(.scaled(.callout).weight(.medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(.scaled(.body))
                .focused(focus)
                .help(shortcut.map { "\(help) (\($0))" } ?? help)
                .accessibilityLabel(label)
                .onExitCommand {
                    if !text.isEmpty { text = "" } else { focus.wrappedValue = false }
                }
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.scaled(.callout))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .pointerStyle(.default)
                .transition(.opacity)
                .help("Clear \(label.lowercased())")
                .accessibilityLabel("Clear \(label.lowercased())")
            } else if !isFocused, let shortcut {
                Text(shortcut)
                    .font(.scaled(.caption))
                    .foregroundStyle(.tertiary)
                    .transition(.opacity)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, Space.md)
        .frame(minHeight: Zoom.pt(32))
        .background(isFocused ? Surface.editor : Surface.countFill, in: Capsule())
        .background(isHovering && !isFocused ? Surface.countFill : .clear, in: Capsule())
        .overlay {
            // Borderless at rest, like the system's sidebar search. Increase Contrast needs an edge.
            if isFocused {
                Capsule().strokeBorder(Palette.accent, lineWidth: 2)
            } else if contrast == .increased {
                Capsule().strokeBorder(Surface.hairline, lineWidth: 1)
            }
        }
        // The whole capsule takes the click, not only the text.
        .contentShape(Capsule())
        .onTapGesture { focus.wrappedValue = true }
        .pointerStyle(.horizontalText)
        .onHover { isHovering = $0 }
        .animation(reduceMotion ? nil : SidebarMotion.hover, value: text.isEmpty)
        .animation(reduceMotion ? nil : SidebarMotion.hover, value: isFocused)
        .animation(reduceMotion ? nil : SidebarMotion.hover, value: isHovering)
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.sm)
    }
}
