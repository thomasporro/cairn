import CoreGraphics

/// Corner radius scale. Nested corners are concentric: inner = outer - inset.
enum Radius {
    /// Compact 16x16 status badges.
    static let badge: CGFloat = 4
    /// Chips, key caps, compact code wells, and inline banners.
    static let xs: CGFloat = 6
    /// Controls and sidebar row highlights.
    static let sm: CGFloat = 8
    /// Row hover fills.
    static let row: CGFloat = 10
    /// Cards and preview frames.
    static let md: CGFloat = 12
    /// Widgets.
    static let lg: CGFloat = 18
    /// Floating glass panels.
    static let xl: CGFloat = 26
}
