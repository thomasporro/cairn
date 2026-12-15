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

/// Liquid Glass segmented control for content headers (Commit Detail tabs, Image Diff modes, Statistics).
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
                            .font(.callout.weight(isSelected ? .semibold : .medium))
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

/// Compact Liquid Glass toggle between Flat List and Tree View for changed-file lists.
struct FileChangeViewModeToggle: View {
    @Binding var mode: FileChangeViewMode

    var body: some View {
        GlassEffectContainer(spacing: Space.xs) {
            HStack(spacing: Space.xs) {
                ForEach(FileChangeViewMode.allCases) { option in
                    let isSelected = mode == option
                    if isSelected {
                        Button {
                            mode = option
                        } label: {
                            Image(systemName: option.symbol)
                        }
                        .buttonStyle(.glassProminent)
                        .controlSize(.small)
                        .help("Show files as \(option.title.lowercased())")
                        .accessibilityLabel("\(option.title) view")
                        .accessibilityAddTraits(.isSelected)
                    } else {
                        Button {
                            mode = option
                        } label: {
                            Image(systemName: option.symbol)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                        .help("Show files as \(option.title.lowercased())")
                        .accessibilityLabel("\(option.title) view")
                    }
                }
            }
        }
    }
}
