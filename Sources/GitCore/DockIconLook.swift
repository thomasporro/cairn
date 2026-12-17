/// Which look macOS gives Dock icons, from System Settings > Appearance > Icon & widget style.
public enum DockIconLook: Equatable, Sendable {
    case light, dark
    /// Clear or Tinted, which only macOS can draw.
    case native

    /// `iconTheme` is the global `AppleIconAppearanceTheme`, such as `RegularDark` or `TintedAutomatic`.
    /// It is missing for the Default style, which stays light even when the system is dark.
    public init(iconTheme: String?, systemIsDark: Bool) {
        switch iconTheme {
        case "RegularDark": self = .dark
        case "RegularAutomatic": self = systemIsDark ? .dark : .light
        case let theme? where theme.hasPrefix("Clear") || theme.hasPrefix("Tinted"): self = .native
        default: self = .light
        }
    }
}
