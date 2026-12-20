import GitCore
import SwiftUI

extension CommitRefKind {
    var iconName: String {
        switch self {
        case .head, .localBranch: "arrow.triangle.branch"
        case .remoteBranch: "cloud"
        case .tag: "tag"
        case .stash: "tray"
        }
    }
}

/// Compact, type-coded ref badge with subtle 1 pt border, leading icon, and optional
/// aggregated remote-tracking segments (mirroring SourceGit's `CommitRefsPresenter`).
struct RefBadgeView: View {
    let badge: CommitRefBadge
    var isSelected: Bool = false
    var actionHint: String? = nil

    @State private var isHovered = false

    init(badge: CommitRefBadge, isSelected: Bool = false, actionHint: String? = nil) {
        self.badge = badge
        self.isSelected = isSelected
        self.actionHint = actionHint
    }

    init(name: String, kind: CommitRefKind, isSelected: Bool = false, actionHint: String? = nil) {
        self.badge = CommitRefBadge(name: name, kind: kind)
        self.isSelected = isSelected
        self.actionHint = actionHint
    }

    private var isInteractive: Bool {
        actionHint != nil
    }

    private var tintColor: Color {
        switch badge.kind {
        case .head: RefBadgePalette.headFill
        case .localBranch: RefBadgePalette.localTint
        case .remoteBranch: RefBadgePalette.remoteTint
        case .tag: RefBadgePalette.tagTint
        case .stash: RefBadgePalette.stashTint
        }
    }

    private var foregroundColor: Color {
        if isSelected {
            return Palette.onAccent
        }
        if badge.kind == .head {
            return RefBadgePalette.headForeground
        }
        return tintColor
    }

    private var backgroundColor: Color {
        if isSelected {
            return Palette.onAccent.opacity(badge.kind == .head ? 0.28 : 0.16)
        }
        if badge.kind == .head {
            return RefBadgePalette.headFill
        }
        return tintColor.opacity(isInteractive && isHovered ? 0.24 : 0.14)
    }

    private var borderColor: Color {
        if isSelected {
            return Palette.onAccent.opacity(0.45)
        }
        if badge.kind == .head {
            return .clear
        }
        return tintColor.opacity(isInteractive && isHovered ? 0.78 : 0.42)
    }

    private var dividerColor: Color {
        if isSelected {
            return Palette.onAccent.opacity(0.45)
        }
        if badge.kind == .head {
            return RefBadgePalette.headForeground.opacity(0.35)
        }
        return tintColor.opacity(0.42)
    }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: Space.xs) {
                if badge.kind == .remoteBranch {
                    RemoteProviderIcon(provider: badge.remoteProvider)
                } else {
                    Image(systemName: badge.kind.iconName)
                        .font(.system(size: Zoom.pt(11), weight: .semibold))
                }
                Text(badge.name)
                    .font(.scaled(.callout).weight(badge.kind == .head ? .semibold : .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(.horizontal, Space.sm)

            ForEach(badge.remotes, id: \.fullName) { remote in
                Rectangle()
                    .fill(dividerColor)
                    .frame(width: 1, height: Zoom.pt(12))

                HStack(spacing: Space.xs) {
                    RemoteProviderIcon(provider: remote.provider)
                    if !badge.hasSingleRemote || remote.differsFromLocalName {
                        Text(remote.displayLabel)
                            .font(.scaled(.callout).italic().weight(.semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .padding(.horizontal, Space.sm)
            }
        }
        .foregroundStyle(foregroundColor)
        .padding(.vertical, 2)
        .background(backgroundColor, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
        .overlay {
            if borderColor != .clear {
                RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 1)
            }
        }
        .help(actionHint.map { "\(badge.helpText) — \($0)" } ?? badge.helpText)
        .onHover { hovering in
            if isInteractive {
                isHovered = hovering
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(badge.helpText)
    }
}
