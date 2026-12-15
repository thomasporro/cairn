import AppKit
import GitCore
import SwiftUI

extension EnvironmentValues {
    @Entry var avatarHostingContext: GitHostingContext? = nil
    @Entry var avatarRepoDirectory: URL? = nil
}

/// Compact author avatar that loads from Gravatar, GitHub, Azure DevOps, GitLab, Codeberg,
/// Gitea/Forgejo, Gitee, or Libravatar, falling back to a deterministic monogram.
struct AuthorAvatarView: View {
    let name: String
    let email: String
    var size: CGFloat = Layout.avatarSize
    var isSelected: Bool = false

    @Environment(\.avatarHostingContext) private var hostingContext
    @Environment(\.avatarRepoDirectory) private var repoDirectory
    private var accountsModel = HostingAccountsModel.shared

    @State private var loadedEmail = ""
    @State private var loadedImage: NSImage?

    private struct LoadKey: Equatable {
        let email: String
        let contextKey: String
        let accountsRevision: Int
    }

    private var initials: String {
        let words = name.split(whereSeparator: \.isWhitespace)
        let chars = words.prefix(2).compactMap(\.first)
        return chars.isEmpty ? "?" : String(chars).uppercased()
    }

    private var tone: Color {
        AvatarPalette.color(for: email.isEmpty ? name : email)
    }

    private var resolvedImage: NSImage? {
        if let cached = AvatarStore.shared.cachedImage(for: email) {
            return cached
        }
        return loadedEmail == email ? loadedImage : nil
    }

    private var badgeShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Radius.badge, style: .continuous)
    }

    var body: some View {
        Group {
            if let image = resolvedImage {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(badgeShape)
                    .overlay {
                        badgeShape
                            .strokeBorder(
                                isSelected ? Palette.onAccent.opacity(0.35) : Color.primary.opacity(0.12),
                                lineWidth: 1
                            )
                    }
            } else {
                Text(initials)
                    .font(.system(size: max(8, size * 0.5), weight: .semibold, design: .rounded))
                    .foregroundStyle(isSelected ? Palette.onAccent : tone)
                    .frame(width: size, height: size)
                    .background(
                        isSelected ? Palette.onAccent.opacity(0.22) : tone.opacity(0.18),
                        in: badgeShape
                    )
                    .overlay {
                        badgeShape
                            .strokeBorder(
                                isSelected ? Palette.onAccent.opacity(0.35) : tone.opacity(0.35),
                                lineWidth: 1
                            )
                    }
            }
        }
        .accessibilityHidden(true)
        .task(id: LoadKey(
            email: email,
            contextKey: hostingContext?.cacheKey ?? "",
            accountsRevision: accountsModel.revision
        )) {
            let currentEmail = email
            if let cached = AvatarStore.shared.cachedImage(for: currentEmail) {
                loadedEmail = currentEmail
                loadedImage = cached
                return
            }
            let image = await AvatarStore.shared.loadImage(
                for: currentEmail,
                hostingContext: hostingContext,
                repoDirectory: repoDirectory
            )
            guard !Task.isCancelled else { return }
            loadedEmail = currentEmail
            loadedImage = image
        }
    }
}
