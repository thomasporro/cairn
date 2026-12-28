import GitCore
import SwiftUI

/// Visual tone for a modal sheet's header icon badge and semantic styling.
enum SheetTone {
    case neutral
    case warning
    case destructive

    @MainActor
    var tint: Color {
        switch self {
        case .neutral: Palette.accentText
        case .warning: SemanticColor.warning
        case .destructive: SemanticColor.error
        }
    }

    /// Symbol on a badge filled with `tint`.
    @MainActor
    var onFill: Color {
        self == .neutral ? Palette.onAccent : SemanticColor.onStatus
    }

    @MainActor
    var fill: Color {
        self == .neutral ? Palette.accent : tint
    }
}

/// Icon at the start of a sheet's header. A solid fill, because a tinted symbol on tinted glass is hard to read.
struct SheetIconBadge: View {
    let symbol: String
    var tone: SheetTone = .neutral

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: Zoom.pt(16), weight: .semibold))
            .foregroundStyle(tone.onFill)
            .frame(width: Layout.sheetIconBadgeSize, height: Layout.sheetIconBadgeSize)
            .background(tone.fill, in: .circle)
    }
}

extension View {
    /// The pop-up picker of a `SheetRow`. As wide as its longest item up to the field width: with
    /// `.fixedSize()` one long branch or account name pushes the whole sheet out of its margins.
    func sheetPopup() -> some View {
        zoomedPopup()
            .labelsHidden()
            .pickerStyle(.menu)
            // Gray in every sheet, not the workspace color.
            .tint(nil)
            // minWidth: a squeezed pop-up rounds its width up, which the row must not pass on.
            .frame(minWidth: 0, maxWidth: Layout.sheetFieldWidth, alignment: .trailing)
    }
}

/// Reusable Liquid Glass icon + title + subtitle header for both form sheets and large tool sheets.
struct SheetHeader<Trailing: View>: View {
    let title: String
    let subtitle: String?
    let symbol: String
    let tone: SheetTone
    @ViewBuilder let trailing: Trailing

    init(
        title: String,
        subtitle: String? = nil,
        symbol: String,
        tone: SheetTone = .neutral,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.tone = tone
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: Space.md) {
            SheetIconBadge(symbol: symbol, tone: tone)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.scaled(.title3).weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.scaled(.callout))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: Space.sm)

            trailing
        }
    }
}

extension SheetHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, symbol: String, tone: SheetTone = .neutral) {
        self.init(title: title, subtitle: subtitle, symbol: symbol, tone: tone) { EmptyView() }
    }
}

/// Unified macOS 26 Liquid Glass modal sheet shell for Cairn.
/// Provides a tinted icon header, structured inset content region, and floating Liquid Glass footer controls.
struct SheetShell<HeaderTrailing: View, Content: View, Footer: View>: View {
    let title: String
    let subtitle: String?
    let symbol: String
    let tone: SheetTone
    let width: CGFloat
    let gridArea: String
    let onCancel: (() -> Void)?
    @ViewBuilder let headerTrailing: HeaderTrailing
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer

    init(
        title: String,
        subtitle: String? = nil,
        symbol: String,
        tone: SheetTone = .neutral,
        width: CGFloat = Layout.sheetWidth,
        gridArea: String,
        onCancel: (() -> Void)? = nil,
        @ViewBuilder headerTrailing: () -> HeaderTrailing,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.tone = tone
        self.width = width
        self.gridArea = gridArea
        self.onCancel = onCancel
        self.headerTrailing = headerTrailing()
        self.content = content()
        self.footer = footer()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            SheetHeader(title: title, subtitle: subtitle, symbol: symbol, tone: tone) {
                headerTrailing
            }
            .gridProbe("\(gridArea)Header", area: gridArea)
            .padding(.horizontal, Space.margin)
            .padding(.top, Space.margin)
            .padding(.bottom, Space.lg)

            // Body
            VStack(alignment: .leading, spacing: Space.md) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .gridProbe("\(gridArea)Body", area: gridArea)
            .padding(.horizontal, Space.margin)
            .padding(.bottom, Space.lg)

            // Floating Liquid Glass footer controls
            GlassEffectContainer(spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    footer
                }
            }
            .buttonBorderShape(.capsule)
            .gridProbe("\(gridArea)Footer", area: gridArea)
            .padding(.horizontal, Space.margin)
            .padding(.bottom, Space.margin)
        }
        .frame(width: width)
        .gridArea(gridArea, inset: Space.margin)
        .noInitialFocus()
        .onExitCommand {
            onCancel?()
        }
    }
}

extension SheetShell where HeaderTrailing == EmptyView {
    init(
        title: String,
        subtitle: String? = nil,
        symbol: String,
        tone: SheetTone = .neutral,
        width: CGFloat = Layout.sheetWidth,
        gridArea: String,
        onCancel: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) {
        self.init(
            title: title,
            subtitle: subtitle,
            symbol: symbol,
            tone: tone,
            width: width,
            gridArea: gridArea,
            onCancel: onCancel,
            headerTrailing: { EmptyView() },
            content: content,
            footer: footer
        )
    }
}

/// Inset card grouping related rows inside a modal sheet.
struct SheetSection<Content: View>: View {
    let title: String?
    @ViewBuilder let content: Content

    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            if let title, !title.isEmpty {
                Text(title)
                    .font(.scaled(.caption).weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, Space.md)
            }

            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .background(
                Surface.sheetSectionFill,
                in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .strokeBorder(Surface.sheetSectionBorder, lineWidth: 1)
            }
        }
    }
}

/// 1 pt hairline separating rows inside a `SheetSection`.
struct SheetRowDivider: View {
    var body: some View {
        Rectangle()
            .fill(Surface.sheetDivider)
            .frame(height: 1)
            .padding(.horizontal, Space.md)
    }
}

/// Label-on-left, control-on-right row inside a `SheetSection`.
struct SheetRow<Control: View>: View {
    let label: String
    let caption: String?
    @ViewBuilder let control: Control

    init(_ label: String, caption: String? = nil, @ViewBuilder control: () -> Control) {
        self.label = label
        self.caption = caption
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: Space.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.scaled(.body))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: true, vertical: false)
                if let caption, !caption.isEmpty {
                    Text(caption)
                        .font(.scaled(.caption))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: Space.sm)
            control
        }
        .frame(minHeight: Space.xxl)
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
    }
}

/// Compact switch row inside a `SheetSection`, with optional warning/helper caption.
struct SheetToggleRow: View {
    let title: String
    let subtitle: String?
    let warning: String?
    @Binding var isOn: Bool
    var disabled: Bool = false

    init(
        _ title: String,
        subtitle: String? = nil,
        warning: String? = nil,
        isOn: Binding<Bool>,
        disabled: Bool = false
    ) {
        self.title = title
        self.subtitle = subtitle
        self.warning = warning
        self._isOn = isOn
        self.disabled = disabled
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(alignment: .center, spacing: Space.md) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.scaled(.body))
                        .foregroundStyle(disabled ? .secondary : .primary)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.scaled(.caption))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: Space.sm)
                Toggle(title, isOn: $isOn)
                    .zoomDrawn()
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(disabled)
            }
            .frame(minHeight: Space.xxl)

            if isOn, let warning, !warning.isEmpty {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.scaled(.caption))
                    .foregroundStyle(SemanticColor.warning)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
    }
}

/// Inline status banner inside a modal sheet (warning, error, or info).
struct SheetBanner<Action: View>: View {
    enum Kind {
        case info
        case warning
        case error

        var symbol: String {
            switch self {
            case .info: "info.circle.fill"
            case .warning: "exclamationmark.triangle.fill"
            case .error: "exclamationmark.circle.fill"
            }
        }

        @MainActor
        var tint: Color {
            switch self {
            case .info: Palette.accentText
            case .warning: SemanticColor.warning
            case .error: SemanticColor.error
            }
        }

        @MainActor
        var fill: Color {
            switch self {
            case .info: Surface.refFill
            case .warning: Surface.warningFill
            case .error: Surface.errorFill
            }
        }
    }

    let kind: Kind
    let message: String
    @ViewBuilder let action: Action

    init(kind: Kind, message: String, @ViewBuilder action: () -> Action) {
        self.kind = kind
        self.message = message
        self.action = action()
    }

    var body: some View {
        HStack(alignment: .center, spacing: Space.sm) {
            Image(systemName: kind.symbol)
                .font(.scaled(.callout))
                .foregroundStyle(kind.tint)
            Text(message)
                .font(.scaled(.caption))
                .foregroundStyle(kind == .error ? SemanticColor.error : .primary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
            action
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .background(kind.fill, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                .strokeBorder(kind.tint.opacity(0.28), lineWidth: 1)
        }
    }
}

extension SheetBanner where Action == EmptyView {
    init(kind: Kind, message: String) {
        self.init(kind: kind, message: message) { EmptyView() }
    }
}

/// Live progress strip for running Git commands inside a modal sheet.
struct SheetProgressStrip: View {
    let text: String

    var body: some View {
        HStack(spacing: Space.sm) {
            ProgressView()
                .controlSize(Zoom.controlSize(.small))
            Text(text)
                .font(.scaled(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                .strokeBorder(Surface.hairline, lineWidth: 1)
        }
    }
}

/// Compact directional flow card displaying a source ref moving into a target ref
/// (used by Merge, Push, Rebase, Cherry-Pick, etc.).
struct SheetRefFlowCard: View {
    let sourceLabel: String
    let sourceName: String
    let sourceKind: CommitRefKind
    let targetLabel: String
    let targetName: String
    let targetKind: CommitRefKind

    var body: some View {
        HStack(spacing: Space.md) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(sourceLabel)
                    .font(.scaled(.caption).weight(.medium))
                    .foregroundStyle(.secondary)
                RefBadgeView(name: sourceName, kind: sourceKind)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "arrow.right")
                .font(.scaled(.callout).weight(.semibold))
                .foregroundStyle(.tertiary)

            VStack(alignment: .leading, spacing: Space.xs) {
                Text(targetLabel)
                    .font(.scaled(.caption).weight(.medium))
                    .foregroundStyle(.secondary)
                RefBadgeView(name: targetName, kind: targetKind)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(Space.md)
        .background(
            Surface.sheetSectionFill,
            in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .strokeBorder(Surface.sheetSectionBorder, lineWidth: 1)
        }
    }
}
