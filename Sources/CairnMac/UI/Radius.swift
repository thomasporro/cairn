import CoreGraphics

/// Corner radius scale. Nested corners are concentric: inner = outer - inset.
enum Radius {
    /// Compact 16x16 status badges.
    static var badge: CGFloat { Zoom.pt(4) }
    /// Chips, key caps, compact code wells, and inline banners.
    static var xs: CGFloat { Zoom.pt(6) }
    /// Controls and sidebar row highlights.
    static var sm: CGFloat { Zoom.pt(8) }
    /// Row hover fills.
    static var row: CGFloat { Zoom.pt(10) }
    /// Cards and preview frames.
    static var md: CGFloat { Zoom.pt(12) }
    /// Widgets.
    static var lg: CGFloat { Zoom.pt(18) }
    /// Floating glass panels.
    static var xl: CGFloat { Zoom.pt(26) }
}
