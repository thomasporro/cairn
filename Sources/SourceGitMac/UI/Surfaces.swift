import AppKit
import SwiftUI

/// Custom surfaces, borders, and diff backgrounds.
/// Every custom color defines light, dark, and high-contrast variants.
enum Surface {
    /// Text editing and code viewing background (commit message, diff, file lists in sheets).
    static let editor = Color(nsColor: .textBackgroundColor)

    /// Hairline border for custom text boxes and code wells.
    static let hairline = Color(
        light: 0x000000, dark: 0xFFFFFF,
        highContrastLight: 0x000000, highContrastDark: 0xFFFFFF,
        alpha: 0.16, darkAlpha: 0.22, highContrastAlpha: 0.48
    )

    /// Neutral translucent capsule fill (counts in sidebar, badges).
    static let countFill = Color(
        light: 0x000000, dark: 0xFFFFFF,
        highContrastLight: 0x000000, highContrastDark: 0xFFFFFF,
        alpha: 0.08, darkAlpha: 0.14, highContrastAlpha: 0.24
    )

    /// Warning banner fill (conflicts, push rejection).
    static let warningFill = Color(
        light: 0xFFF4E5, dark: 0x3D260A,
        highContrastLight: 0xFFE3BD, highContrastDark: 0x573409
    )

    /// Error banner fill (git command failure).
    static let errorFill = Color(
        light: 0xFDECEC, dark: 0x3D1418,
        highContrastLight: 0xFAD1D1, highContrastDark: 0x5C1B22
    )

    /// Diff line backgrounds.
    static let diffAddedFill = Color(
        light: 0xE6F6EC, dark: 0x153522,
        highContrastLight: 0xC8EDD6, highContrastDark: 0x1C4D30
    )

    static let diffDeletedFill = Color(
        light: 0xFCE8E8, dark: 0x3D171A,
        highContrastLight: 0xF8CACA, highContrastDark: 0x591F24
    )

    static let diffIndicatorFill = Color(
        light: 0xEBF3FE, dark: 0x162942,
        highContrastLight: 0xD2E4FC, highContrastDark: 0x1F3C61
    )

    /// Filler cell in side-by-side diff when one side has no matching line.
    static let diffEmptyFill = Color(
        light: 0x000000, dark: 0xFFFFFF,
        highContrastLight: 0x000000, highContrastDark: 0xFFFFFF,
        alpha: 0.04, darkAlpha: 0.05, highContrastAlpha: 0.10
    )

    /// Accent-tinted pill fill (branch/tag ref badges).
    @MainActor
    static var refFill: Color {
        Palette.accent.opacity(0.16)
    }
}

/// Semantic git status and feedback colors with four-mode contrast support.
/// Always pair with a letter badge, icon, or word — never color alone.
enum SemanticColor {
    static let added = Color(
        light: 0x157F3D, dark: 0x4ADE80,
        highContrastLight: 0x0D5B2B, highContrastDark: 0x86EFAC
    )

    static let deleted = Color(
        light: 0xC81E2B, dark: 0xF87171,
        highContrastLight: 0x99121D, highContrastDark: 0xFCA5A5
    )

    static let modified = Color(
        light: 0xB45309, dark: 0xFBBF24,
        highContrastLight: 0x8A3C04, highContrastDark: 0xFDE68A
    )

    static let renamed = Color(
        light: 0x7C3AED, dark: 0xC084FC,
        highContrastLight: 0x5B21B6, highContrastDark: 0xDDD6FE
    )

    static let untracked = Color(
        light: 0x0369A1, dark: 0x38BDF8,
        highContrastLight: 0x074D75, highContrastDark: 0x7DD3FC
    )

    static let warning = Color(
        light: 0xB45309, dark: 0xFBBF24,
        highContrastLight: 0x8A3C04, highContrastDark: 0xFDE68A
    )

    static let error = Color(
        light: 0xC81E2B, dark: 0xF87171,
        highContrastLight: 0x99121D, highContrastDark: 0xFCA5A5
    )

    static func badgeFill(for color: Color) -> Color {
        color.opacity(0.16)
    }
}
