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

    var body: some View {
        let isFocused = focus.wrappedValue
        HStack(spacing: Space.sm) {
            Image(systemName: "magnifyingglass")
                .font(.scaled(.callout).weight(.medium))
                .foregroundStyle(isFocused ? Palette.accentText : .secondary)
                .animation(reduceMotion ? nil : SidebarMotion.hover, value: isFocused)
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
                .transition(.opacity)
                .help("Clear \(label.lowercased())")
                .accessibilityLabel("Clear \(label.lowercased())")
            } else if !isFocused, let shortcut {
                Text(shortcut)
                    .font(.scaled(.caption).monospaced())
                    .foregroundStyle(.tertiary)
                    .transition(.opacity)
                    .accessibilityHidden(true)
            }
        }
        .animation(reduceMotion ? nil : SidebarMotion.hover, value: text.isEmpty)
        .animation(reduceMotion ? nil : SidebarMotion.hover, value: isFocused)
        .padding(.horizontal, Space.md)
        .frame(minHeight: Zoom.pt(32))
        .background(Surface.countFill, in: Capsule())
        .overlay(Capsule().strokeBorder(isFocused ? Palette.accent.opacity(0.45) : Surface.hairline, lineWidth: 1))
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.sm)
    }
}
