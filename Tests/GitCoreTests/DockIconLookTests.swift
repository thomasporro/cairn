import Testing
@testable import GitCore

@Test(arguments: [
    (nil, true, DockIconLook.light),
    (nil, false, .light),
    ("RegularLight", true, .light),
    ("RegularDark", false, .dark),
    ("RegularAutomatic", true, .dark),
    ("RegularAutomatic", false, .light),
    ("ClearLight", true, .native),
    ("TintedDark", true, .native),
] as [(String?, Bool, DockIconLook)])
func dockIconFollowsTheIconStyleNotTheSystemTheme(theme: String?, systemIsDark: Bool, look: DockIconLook) {
    #expect(DockIconLook(iconTheme: theme, systemIsDark: systemIsDark) == look)
}
