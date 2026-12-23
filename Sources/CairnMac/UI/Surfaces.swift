import AppKit
import SwiftUI

/// Custom surfaces, borders, and diff backgrounds.
/// Every custom color defines light, dark, and high-contrast variants.
enum Surface {
    /// Text editing and code viewing background (commit message, diff, file lists in sheets).
    static let editor = Color(nsColor: .textBackgroundColor)

    /// Behind the toolbar and repository tabs, so pane dividers stop below them.
    static let titleBar = Color(nsColor: .windowBackgroundColor)

    /// `NightSky`, behind the toolbar of a nightly build: night in dark mode, dawn in light mode.
    static let nightSky = Color(
        light: 0xAEBBFC, dark: 0x0A1040,
        highContrastLight: 0xAEBBFC, highContrastDark: 0x0A1040
    )
    /// The lower end of the sky: the warm light of dawn, or more night.
    static let nightSkyHorizon = Color(
        light: 0xFFC4C4, dark: 0x0A1040,
        highContrastLight: 0xFFC4C4, highContrastDark: 0x0A1040
    )

    /// Hairline border for custom text boxes and code wells.
    static let hairline = Color(
        light: 0x000000, dark: 0xFFFFFF,
        highContrastLight: 0x000000, highContrastDark: 0xFFFFFF,
        alpha: 0.16, darkAlpha: 0.22, highContrastAlpha: 0.48
    )

    /// Subtle inset card fill inside modal sheets.
    static let sheetSectionFill = Color(
        light: 0x000000, dark: 0xFFFFFF,
        highContrastLight: 0x000000, highContrastDark: 0xFFFFFF,
        alpha: 0.03, darkAlpha: 0.045, highContrastAlpha: 0.07
    )

    /// Crisp 1 pt border framing inset cards inside modal sheets.
    static let sheetSectionBorder = Color(
        light: 0x000000, dark: 0xFFFFFF,
        highContrastLight: 0x000000, highContrastDark: 0xFFFFFF,
        alpha: 0.09, darkAlpha: 0.11, highContrastAlpha: 0.30
    )

    /// Soft 1 pt separator between rows or sections inside modal sheets.
    static let sheetDivider = Color(
        light: 0x000000, dark: 0xFFFFFF,
        highContrastLight: 0x000000, highContrastDark: 0xFFFFFF,
        alpha: 0.07, darkAlpha: 0.09, highContrastAlpha: 0.24
    )

    /// Whisper-subtle wash anchoring the bottom action bar of modal sheets.
    static let sheetFooterFill = Color(
        light: 0x000000, dark: 0xFFFFFF,
        highContrastLight: 0x000000, highContrastDark: 0xFFFFFF,
        alpha: 0.025, darkAlpha: 0.03, highContrastAlpha: 0.06
    )

    /// Neutral translucent capsule fill (counts in sidebar, badges).
    static let countFill = Color(
        light: 0x000000, dark: 0xFFFFFF,
        highContrastLight: 0x000000, highContrastDark: 0xFFFFFF,
        alpha: 0.08, darkAlpha: 0.14, highContrastAlpha: 0.24
    )

    /// Hover fill for compact icon buttons (sidebar section headers, inline actions).
    static let controlHoverFill = Color(
        light: 0x000000, dark: 0xFFFFFF,
        highContrastLight: 0x000000, highContrastDark: 0xFFFFFF,
        alpha: 0.13, darkAlpha: 0.20, highContrastAlpha: 0.34
    )

    /// Pressed fill for compact icon buttons.
    static let controlPressFill = Color(
        light: 0x000000, dark: 0xFFFFFF,
        highContrastLight: 0x000000, highContrastDark: 0xFFFFFF,
        alpha: 0.18, darkAlpha: 0.26, highContrastAlpha: 0.42
    )

    /// Recessed track fill behind the repository tab strip.
    static let tabTrackFill = Color(
        light: 0x000000, dark: 0x000000,
        highContrastLight: 0x000000, highContrastDark: 0x000000,
        alpha: 0.05, darkAlpha: 0.24, highContrastAlpha: 0.12
    )

    /// Elevated active tab pill in the repository tab strip (key window).
    static let tabActiveFill = Color(
        light: 0xFFFFFF, dark: 0xFFFFFF,
        highContrastLight: 0xFFFFFF, highContrastDark: 0xFFFFFF,
        alpha: 0.92, darkAlpha: 0.14, highContrastAlpha: 0.28
    )

    /// Dimmed active tab pill when the window is inactive.
    static let tabActiveInactiveWindowFill = Color(
        light: 0xFFFFFF, dark: 0xFFFFFF,
        highContrastLight: 0xFFFFFF, highContrastDark: 0xFFFFFF,
        alpha: 0.56, darkAlpha: 0.08, highContrastAlpha: 0.16
    )

    /// Hairline border around the active tab pill.
    static let tabActiveBorder = Color(
        light: 0x000000, dark: 0xFFFFFF,
        highContrastLight: 0x000000, highContrastDark: 0xFFFFFF,
        alpha: 0.09, darkAlpha: 0.14, highContrastAlpha: 0.36
    )

    /// Hover fill for an inactive tab pill.
    static let tabHoverFill = Color(
        light: 0x000000, dark: 0xFFFFFF,
        highContrastLight: 0x000000, highContrastDark: 0xFFFFFF,
        alpha: 0.05, darkAlpha: 0.07, highContrastAlpha: 0.14
    )

    /// Subtle elevation shadow under the active tab pill.
    static let tabShadow = Color(
        light: 0x000000, dark: 0x000000,
        highContrastLight: 0x000000, highContrastDark: 0x000000,
        alpha: 0.08, darkAlpha: 0.24, highContrastAlpha: 0.16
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

    static let diffAddedWordFill = Color(
        light: 0xB8EBC9, dark: 0x225E3B,
        highContrastLight: 0x92DEA9, highContrastDark: 0x2E7D4F
    )

    static let diffDeletedFill = Color(
        light: 0xFCE8E8, dark: 0x3D171A,
        highContrastLight: 0xF8CACA, highContrastDark: 0x591F24
    )

    static let diffDeletedWordFill = Color(
        light: 0xF7BEBE, dark: 0x6E262B,
        highContrastLight: 0xF09B9B, highContrastDark: 0x8C3138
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

    /// Lines from Mine and Theirs in the conflict editor. Blue and violet, since neither side is an addition or a deletion.
    static let conflictMineFill = Color(
        light: 0xE3F0FD, dark: 0x14304A,
        highContrastLight: 0xC4E0FB, highContrastDark: 0x1B4468
    )

    static let conflictTheirsFill = Color(
        light: 0xF0E9FD, dark: 0x2E2348,
        highContrastLight: 0xDDCDFB, highContrastDark: 0x423168
    )

    /// Accent-tinted pill fill (branch/tag ref badges).
    @MainActor
    static var refFill: Color {
        Palette.accent.opacity(0.16)
    }

    /// Soft accent-tinted fill for selected rows in dense data views (commit history).
    @MainActor
    static var selectionFill: Color {
        Palette.accent.opacity(0.28)
    }

    /// Subtle accent hairline border for selected rows in dense data views.
    @MainActor
    static var selectionBorder: Color {
        Palette.accent.opacity(0.55)
    }

    /// Subtle highlight fill for rows matching an active commit search.
    @MainActor
    static var searchMatchFill: Color {
        Palette.accent.opacity(0.11)
    }

    /// Inline text highlight background for matched substrings in History search.
    static let searchHighlightFill = Color(
        light: 0xFDE68A, dark: 0x854D0E,
        highContrastLight: 0xFACC15, highContrastDark: 0xA16207,
        alpha: 0.72, darkAlpha: 0.65, highContrastAlpha: 0.85
    )

    /// Soft warm wash behind the current HEAD commit row in commit history.
    static let headRowFill = Color(
        light: 0xD97706, dark: 0xE5A024,
        highContrastLight: 0xB45309, highContrastDark: 0xFBBF24,
        alpha: 0.12, darkAlpha: 0.15, highContrastAlpha: 0.22
    )

    /// Subtle warm hairline border framing the current HEAD commit row.
    static let headRowBorder = Color(
        light: 0xD97706, dark: 0xE5A024,
        highContrastLight: 0xB45309, highContrastDark: 0xFBBF24,
        alpha: 0.36, darkAlpha: 0.40, highContrastAlpha: 0.65
    )
}

/// Four-mode adaptive colors for type-coded Git ref badges (HEAD, local, remote, tag, stash).
enum RefBadgePalette {
    static let headFill = Color(
        light: 0xD97706, dark: 0xE5A024,
        highContrastLight: 0xB45309, highContrastDark: 0xFBBF24
    )
    static let headForeground = Color(
        light: 0xFFFFFF, dark: 0x1A1A1A,
        highContrastLight: 0xFFFFFF, highContrastDark: 0x000000
    )

    static let localTint = Color(
        light: 0x0369A1, dark: 0x38BDF8,
        highContrastLight: 0x074D75, highContrastDark: 0x7DD3FC
    )
    static let remoteTint = Color(
        light: 0xB45309, dark: 0xF59E0B,
        highContrastLight: 0x92400E, highContrastDark: 0xFCD34D
    )
    static let tagTint = Color(
        light: 0x6D28D9, dark: 0xA78BFA,
        highContrastLight: 0x5B21B6, highContrastDark: 0xC4B5FD
    )
    static let stashTint = Color(
        light: 0x52525B, dark: 0xA1A1AA,
        highContrastLight: 0x3F3F46, highContrastDark: 0xD4D4D8
    )
}

/// Deterministic four-mode adaptive colors for author monogram avatars.
enum AvatarPalette {
    static let tones: [Color] = [
        Color(light: 0x2563EB, dark: 0x60A5FA, highContrastLight: 0x1D4ED8, highContrastDark: 0x93C5FD),
        Color(light: 0x0891B2, dark: 0x22D3EE, highContrastLight: 0x0E7490, highContrastDark: 0x67E8F9),
        Color(light: 0x059669, dark: 0x34D399, highContrastLight: 0x047857, highContrastDark: 0x6EE7B7),
        Color(light: 0xD97706, dark: 0xFBBF24, highContrastLight: 0xB45309, highContrastDark: 0xFDE68A),
        Color(light: 0xDC2626, dark: 0xF87171, highContrastLight: 0xB91C1C, highContrastDark: 0xFCA5A5),
        Color(light: 0x7C3AED, dark: 0xA78BFA, highContrastLight: 0x5B21B6, highContrastDark: 0xC4B5FD),
        Color(light: 0xC026D3, dark: 0xE879F9, highContrastLight: 0xA21CAF, highContrastDark: 0xF0ABFC),
        Color(light: 0x0D9488, dark: 0x2DD4BF, highContrastLight: 0x0F766E, highContrastDark: 0x5EEAD4),
    ]

    static func color(for key: String) -> Color {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in key.lowercased().utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return tones[Int(hash % UInt64(tones.count))]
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

    /// Color for a one-letter `git diff --name-status` code.
    static func forStatus(_ status: String) -> Color {
        switch status {
        case "A": added
        case "D": deleted
        case "R", "C": renamed
        default: modified
        }
    }
}

/// Syntax colors for code previews (revision file viewer), Xcode-like, four-mode.
enum CodeColor {
    static let keyword = Color(
        light: 0x9B2393, dark: 0xFF7AB2,
        highContrastLight: 0x6E1A69, highContrastDark: 0xFFA3CC
    )
    static let string = Color(
        light: 0xC41A16, dark: 0xFF8170,
        highContrastLight: 0x8F120F, highContrastDark: 0xFFA99D
    )
    static let comment = Color(
        light: 0x5D6C79, dark: 0x7F8C98,
        highContrastLight: 0x3E4A55, highContrastDark: 0xA9B4BE
    )
    static let number = Color(
        light: 0x1C00CF, dark: 0xD9C97C,
        highContrastLight: 0x14009A, highContrastDark: 0xEADF9F
    )
    static let type = Color(
        light: 0x0B4F79, dark: 0x6BDFFF,
        highContrastLight: 0x073756, highContrastDark: 0x9CEBFF
    )
    static let attribute = Color(
        light: 0x643820, dark: 0xFFA14F,
        highContrastLight: 0x4A2613, highContrastDark: 0xFFC085
    )
}

/// Ten adaptive lane colors for the commit graph (ported from C# CommitGraph default pens),
/// with light, dark, and high-contrast variants.
enum GraphPalette {
    static let lanes: [Color] = [
        Color(light: 0xD97706, dark: 0xFB923C, highContrastLight: 0xB45309, highContrastDark: 0xFDBA74), // Orange
        Color(light: 0x16A34A, dark: 0x4ADE80, highContrastLight: 0x15803D, highContrastDark: 0x86EFAC), // Green
        Color(light: 0x0891B2, dark: 0x22D3EE, highContrastLight: 0x0E7490, highContrastDark: 0x67E8F9), // Turquoise
        Color(light: 0x65A30D, dark: 0xA3E635, highContrastLight: 0x4D7C0F, highContrastDark: 0xBEF264), // Olive
        Color(light: 0xC026D3, dark: 0xE879F9, highContrastLight: 0xA21CAF, highContrastDark: 0xF0ABFC), // Magenta
        Color(light: 0xDC2626, dark: 0xF87171, highContrastLight: 0xB91C1C, highContrastDark: 0xFCA5A5), // Red
        Color(light: 0xCA8A04, dark: 0xFACC15, highContrastLight: 0xA16207, highContrastDark: 0xFDE047), // Gold
        Color(light: 0x059669, dark: 0x34D399, highContrastLight: 0x047857, highContrastDark: 0x6EE7B7), // Emerald
        Color(light: 0x2563EB, dark: 0x60A5FA, highContrastLight: 0x1D4ED8, highContrastDark: 0x93C5FD), // RoyalBlue
        Color(light: 0x0D9488, dark: 0x2DD4BF, highContrastLight: 0x0F766E, highContrastDark: 0x5EEAD4), // Teal
    ]

    static func color(at index: Int) -> Color {
        guard !lanes.isEmpty else { return .secondary }
        let safe = ((index % lanes.count) + lanes.count) % lanes.count
        return lanes[safe]
    }
}
