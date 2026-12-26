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
    var isSelected = false

    @State private var loadedImage: NSImage?

    var body: some View {
        let drawing = AuthorAvatarDrawing(
            name: name, email: email, image: AvatarStore.shared.cachedImage(for: email) ?? loadedImage,
            isSelected: isSelected
        )
        Canvas { context, size in drawing.draw(in: context, rect: CGRect(origin: .zero, size: size)) }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
            .loadsAvatar(for: email, into: $loadedImage)
    }
}

/// The avatar's pixels, for a `Canvas`: History draws it with the rest of the row.
@MainActor struct AuthorAvatarDrawing {
    let name: String
    let email: String
    let image: NSImage?
    var isSelected = false

    private var initials: String {
        let words = name.split(whereSeparator: \.isWhitespace)
        let chars = words.prefix(2).compactMap(\.first)
        return chars.isEmpty ? "?" : String(chars).uppercased()
    }

    func draw(in context: GraphicsContext, rect: CGRect) {
        let badge = Path(roundedRect: rect, cornerRadius: Radius.badge, style: .continuous)
        // Half a point in, so that the whole line is inside the badge.
        let border = Path(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: Radius.badge - 0.5, style: .continuous)
        if let image {
            var clipped = context
            clipped.clip(to: badge)
            let fill = max(rect.width / max(image.size.width, 1), rect.height / max(image.size.height, 1))
            let size = CGSize(width: image.size.width * fill, height: image.size.height * fill)
            clipped.draw(
                Image(nsImage: image).interpolation(.high),
                in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height)
            )
            context.stroke(border, with: .color(isSelected ? Palette.onAccent.opacity(0.35) : .primary.opacity(0.12)), lineWidth: 1)
        } else {
            let tone = isSelected ? Palette.onAccent : AvatarPalette.color(for: email.isEmpty ? name : email)
            context.fill(badge, with: .color(tone.opacity(isSelected ? 0.22 : 0.18)))
            let font = Font.system(size: max(8, rect.width * 0.5), weight: .semibold, design: .rounded)
            context.draw(Text(initials).font(font).foregroundStyle(tone), at: CGPoint(x: rect.midX, y: rect.midY))
            context.stroke(border, with: .color(tone.opacity(0.35)), lineWidth: 1)
        }
    }
}

extension View {
    /// Puts the author's picture in `image` once it is loaded; nil when there is none.
    func loadsAvatar(for email: String, into image: Binding<NSImage?>) -> some View {
        modifier(AvatarLoader(email: email, image: image))
    }
}

private struct AvatarLoader: ViewModifier {
    let email: String
    @Binding var image: NSImage?

    @Environment(\.avatarHostingContext) private var hostingContext
    @Environment(\.avatarRepoDirectory) private var repoDirectory
    private let accountsModel = HostingAccountsModel.shared

    private struct LoadKey: Equatable {
        let email: String
        let contextKey: String
        let accountsRevision: Int
        let isOn: Bool
    }

    func body(content: Content) -> some View {
        content.task(id: LoadKey(
            email: email,
            contextKey: hostingContext?.cacheKey ?? "",
            accountsRevision: accountsModel.revision,
            isOn: AppSettings.shared.value.showsAvatars
        )) {
            if let cached = AvatarStore.shared.cachedImage(for: email) {
                if image !== cached { image = cached }
                return
            }
            // Never the picture of the author before.
            if image != nil { image = nil }
            let loaded = await AvatarStore.shared.loadImage(for: email, hostingContext: hostingContext, repoDirectory: repoDirectory)
            guard !Task.isCancelled, let loaded else { return }
            image = loaded
        }
    }
}
