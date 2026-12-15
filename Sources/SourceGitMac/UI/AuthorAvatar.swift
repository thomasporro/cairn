import SwiftUI

/// Compact deterministic monogram avatar for commit authors and committers.
struct AuthorAvatarView: View {
    let name: String
    let email: String
    var size: CGFloat = Layout.avatarSize
    var isSelected: Bool = false

    private var initials: String {
        let words = name.split(whereSeparator: \.isWhitespace)
        let chars = words.prefix(2).compactMap(\.first)
        return chars.isEmpty ? "?" : String(chars).uppercased()
    }

    private var tone: Color {
        AvatarPalette.color(for: email.isEmpty ? name : email)
    }

    var body: some View {
        Text(initials)
            .font(.system(size: max(8, size * 0.5), weight: .semibold, design: .rounded))
            .foregroundStyle(isSelected ? Palette.onAccent : tone)
            .frame(width: size, height: size)
            .background(
                isSelected ? Palette.onAccent.opacity(0.22) : tone.opacity(0.18),
                in: RoundedRectangle(cornerRadius: Radius.badge, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: Radius.badge, style: .continuous)
                    .strokeBorder(isSelected ? Palette.onAccent.opacity(0.35) : tone.opacity(0.35), lineWidth: 1)
            }
            .accessibilityHidden(true)
    }
}
