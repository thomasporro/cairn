import AppKit
import SwiftUI

/// Display mode for changed-file lists (flat path list vs. compacted folder tree).
enum FileChangeViewMode: String, CaseIterable, Identifiable {
    case list
    case tree

    var id: String { rawValue }

    var title: String {
        switch self {
        case .list: "List"
        case .tree: "Tree"
        }
    }

    var symbol: String {
        switch self {
        case .list: "list.bullet"
        case .tree: "list.bullet.indent"
        }
    }
}

/// Liquid Glass segmented control for content headers (Image Diff modes, Statistics).
struct GlassSegmentedControl<Option: Hashable & Identifiable>: View where Option.ID: Sendable {
    let options: [Option]
    @Binding var selection: Option
    let label: (Option) -> String

    @Namespace private var pillNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GlassEffectContainer(spacing: 2) {
            HStack(spacing: 2) {
                ForEach(options) { option in
                    let isSelected = selection == option
                    Button {
                        if reduceMotion {
                            selection = option
                        } else {
                            withAnimation(.snappy(duration: 0.2)) {
                                selection = option
                            }
                        }
                    } label: {
                        Text(label(option))
                            .font(.scaled(.callout).weight(isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? .primary : .secondary)
                            .lineLimit(1)
                            .padding(.horizontal, Space.md)
                            .padding(.vertical, Space.xs)
                            .frame(maxWidth: .infinity)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(isSelected ? .regular.interactive() : .identity, in: Capsule())
                    .glassEffectID(option.id, in: pillNamespace)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(2)
            .background(Surface.countFill, in: Capsule())
        }
    }
}

/// Switch between Flat List and Tree View for changed-file lists.
/// Not a segmented `Picker`: in the key window that paints the active side solid accent, which outshouts the diff.
struct FileChangeViewModeToggle: View {
    @Binding var mode: FileChangeViewMode

    var body: some View {
        HStack(spacing: 2) {
            ForEach(FileChangeViewMode.allCases) { option in
                Toggle("\(option.title) view", systemImage: option.symbol, isOn: Binding(
                    get: { mode == option },
                    set: { _ in mode = option }
                ))
                .help("Show files as a \(option.title.lowercased())")
            }
        }
        .toggleStyle(.quietIcon)
    }
}

/// Icon button for dense content headers: no fill until hovered.
struct QuietIconButtonStyle: ButtonStyle {
    var isOn = false

    func makeBody(configuration: Configuration) -> some View {
        QuietIcon(isOn: isOn, isPressed: configuration.isPressed) { configuration.label }
    }

    private struct QuietIcon<Label: View>: View {
        let isOn: Bool
        let isPressed: Bool
        @ViewBuilder let label: Label
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false

        var body: some View {
            label
                .labelStyle(.iconOnly)
                .font(.scaled(.callout))
                .foregroundStyle(isEnabled ? AnyShapeStyle(isOn ? .primary : .secondary) : AnyShapeStyle(.quaternary))
                .frame(width: Layout.headerIconWidth, height: Layout.headerIconHeight)
                .background(fill, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                .contentShape(Rectangle())
                .onHover { isHovered = $0 }
        }

        private var fill: Color {
            if isPressed { return Surface.controlPressFill }
            if isHovered && isEnabled { return Surface.controlHoverFill }
            return isOn ? Surface.countFill : .clear
        }
    }
}

/// Toggle for dense content headers. "On" is a neutral fill, so the code below keeps the strong color.
struct QuietIconToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            configuration.label
        }
        .buttonStyle(QuietIconButtonStyle(isOn: configuration.isOn))
        .accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}

/// Glass for every button beside the primary one. Plain `.glass` fills with the workspace color or accent, like a primary button.
struct SecondaryGlassButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(configuration)
            .zoomedButtonStyle(.glass)
            .tint(nil)
    }
}

extension PrimitiveButtonStyle where Self == SecondaryGlassButtonStyle {
    static var secondaryGlass: SecondaryGlassButtonStyle { SecondaryGlassButtonStyle() }
}

extension ButtonStyle where Self == QuietIconButtonStyle {
    static var quietIcon: QuietIconButtonStyle { QuietIconButtonStyle() }
}

extension ToggleStyle where Self == QuietIconToggleStyle {
    static var quietIcon: QuietIconToggleStyle { QuietIconToggleStyle() }
}

/// Overflow (`…`) menu that matches `.quietIcon` buttons.
struct QuietOverflowMenu<Content: View>: View {
    let title: String
    var systemImage = "ellipsis"
    /// Tooltip, when it says more than the title.
    var help: String?
    @ViewBuilder let content: Content

    var body: some View {
        Menu {
            content
        } label: {
            Label(title, systemImage: systemImage)
                .labelStyle(.iconOnly)
        }
        .menuStyle(.button)
        .buttonStyle(.quietIcon)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(help ?? title)
    }
}

/// Copies `text` and shows a checkmark for a moment.
struct CopyButton: View {
    let title: String
    let text: String
    @State private var copies = 0
    @State private var showsCheck = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copies += 1
        } label: {
            Label(showsCheck ? "Copied" : title, systemImage: showsCheck ? "checkmark" : "doc.on.doc")
        }
        .buttonStyle(.quietIcon)
        .help(title)
        .task(id: copies) {
            guard copies > 0 else { return }
            showsCheck = true
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { showsCheck = false }
        }
        .onChange(of: text) { showsCheck = false }
    }
}

/// `+184 -29`, always with its sign so color is not the only cue.
struct DiffStatLabel: View {
    let added: Int
    let deleted: Int

    var body: some View {
        HStack(spacing: Space.xs) {
            Text("+\(added)").foregroundStyle(SemanticColor.added)
            Text("-\(deleted)").foregroundStyle(SemanticColor.deleted)
        }
        .font(.scaled(.caption).monospacedDigit())
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(added) lines added, \(deleted) lines deleted")
    }
}
