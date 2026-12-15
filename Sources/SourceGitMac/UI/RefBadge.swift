import GitCore
import SwiftUI

/// Visual classification for a Git ref badge in history rows and commit details.
enum RefBadgeKind: Equatable {
    case head
    case localBranch
    case remoteBranch
    case tag
    case stash

    var iconName: String {
        switch self {
        case .head, .localBranch, .remoteBranch: "arrow.triangle.branch"
        case .tag: "tag"
        case .stash: "tray"
        }
    }
}

/// Classifies raw ref names against the repository's known branches and tags.
struct RefClassifier {
    let currentBranchName: String?
    let tagNames: Set<String>
    let remoteBranchNames: Set<String>

    init(branches: [Branch], tags: [Tag]) {
        currentBranchName = branches.first(where: \.isCurrent)?.name
        tagNames = Set(tags.map(\.name))
        remoteBranchNames = Set(branches.filter(\.isRemote).map(\.name))
    }

    func kind(for ref: String, isCommitHead: Bool) -> RefBadgeKind {
        if ref == "HEAD" || (isCommitHead && ref == currentBranchName) {
            return .head
        }
        if ref.hasPrefix("stash@") || ref == "refs/stash" {
            return .stash
        }
        if tagNames.contains(ref) {
            return .tag
        }
        if remoteBranchNames.contains(ref) {
            return .remoteBranch
        }
        return .localBranch
    }
}

/// Compact, type-coded ref badge with subtle 1 pt border and leading icon.
struct RefBadgeView: View {
    let name: String
    let kind: RefBadgeKind
    var isSelected: Bool = false

    private var tintColor: Color {
        switch kind {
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
        if kind == .head {
            return RefBadgePalette.headForeground
        }
        return tintColor
    }

    private var backgroundColor: Color {
        if isSelected {
            return Palette.onAccent.opacity(kind == .head ? 0.28 : 0.16)
        }
        if kind == .head {
            return RefBadgePalette.headFill
        }
        return tintColor.opacity(0.14)
    }

    private var borderColor: Color {
        if isSelected {
            return Palette.onAccent.opacity(0.45)
        }
        if kind == .head {
            return .clear
        }
        return tintColor.opacity(0.42)
    }

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: kind.iconName)
                .font(.system(size: 9, weight: .semibold))
            Text(name)
                .font(.caption.weight(kind == .head ? .semibold : .medium))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .foregroundStyle(foregroundColor)
        .padding(.horizontal, Space.xs)
        .padding(.vertical, 1)
        .background(backgroundColor, in: RoundedRectangle(cornerRadius: Radius.badge, style: .continuous))
        .overlay {
            if borderColor != .clear {
                RoundedRectangle(cornerRadius: Radius.badge, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 1)
            }
        }
        .help(name)
    }
}
