import CoreGraphics

/// Shared column, sheet, and control widths on the 4 pt grid.
enum Layout {
    // Window, History and detail panes and the two big sheet sizes stay fixed at every zoom so the window still fits the screen.
    // Main window
    static let windowMinWidth: CGFloat = 1120
    static let windowMinHeight: CGFloat = 640
    static let windowDefaultWidth: CGFloat = 1280
    static let windowDefaultHeight: CGFloat = 800

    // Repository tab strip (S-031)
    static var tabBarHeight: CGFloat { Zoom.pt(36) }
    static var tabControlHeight: CGFloat { Zoom.pt(28) }
    static var tabCloseButtonSize: CGFloat { Zoom.pt(16) }
    static var tabDividerHeight: CGFloat { Zoom.pt(12) }
    static var paletteListHeight: CGFloat { Zoom.pt(360) }

    // Blame sheet (S-033)
    static let blameSheetWidth: CGFloat = 960
    static let blameSheetHeight: CGFloat = 640
    /// Timeline, files and diff side by side.
    static let recoverySheetWidth: CGFloat = 1180
    static var blameGutterWidth: CGFloat { Zoom.pt(280) }
    static var blameLineNumberWidth: CGFloat { Zoom.pt(48) }
    static var blameRowHeight: CGFloat { Zoom.pt(20) }

    // Conflict editor sheet (S-073)
    static let conflictSheetWidth: CGFloat = 1080
    static let conflictSheetMinHeight: CGFloat = 640
    static let conflictSheetMaxHeight: CGFloat = 960
    /// Part of the window that stays visible around the sheet.
    static let conflictSheetWindowInset: CGFloat = 120
    /// Every row has this height, so the three panes line up. Fits a mini button.
    static var conflictRowMinHeight: CGFloat { Zoom.pt(24) }
    /// Fits a regular size button with air above and below.
    static var conflictHeaderHeight: CGFloat { Zoom.pt(36) }
    /// Column of the tick boxes beside the lines of Mine and Theirs.
    static var conflictTickWidth: CGFloat { Zoom.pt(28) }

    // File history sheet (S-034)
    static var fileHistoryListMin: CGFloat { Zoom.pt(260) }
    static var fileHistoryListIdeal: CGFloat { Zoom.pt(320) }
    static var fileHistoryListMax: CGFloat { Zoom.pt(440) }
    static var compareRevisionMaxWidth: CGFloat { Zoom.pt(320) }
    static var commitDetailTabsWidth: CGFloat { Zoom.pt(240) }
    static var lfsDiffMaxWidth: CGFloat { Zoom.pt(640) }
    static var imageDiffSliderWidth: CGFloat { Zoom.pt(320) }
    static var cloneLogHeight: CGFloat { Zoom.pt(120) }
    static var cloneListHeight: CGFloat { Zoom.pt(200) }

    // Split view columns
    /// Zoomed in, a sidebar kept at its 100 % width (most often the ideal) needs as much more room as its text.
    static var sidebarMin: CGFloat { Zoom.pt(Zoom.scale > 1 ? 208 : 180) }
    static var sidebarIdeal: CGFloat { Zoom.pt(208) }
    static var sidebarRemoteIconSize: CGFloat { Zoom.pt(16) }
    static var localChangesMin: CGFloat { Zoom.pt(260) }
    static var localChangesIdeal: CGFloat { Zoom.pt(320) }
    static let historyMin: CGFloat = 460
    static let historyIdeal: CGFloat = 560
    static let detailMin: CGFloat = 400
    static let detailIdeal: CGFloat = 512

    // Detail split heights
    static let historySplitTopMin: CGFloat = 180
    static let historySplitTopIdeal: CGFloat = 400
    static let historySplitBottomMin: CGFloat = 260
    static let historySplitBottomIdeal: CGFloat = 400
    static var sectionListMinHeight: CGFloat { Zoom.pt(100) }
    static var commitFilesMinHeight: CGFloat { Zoom.pt(120) }
    static var commitFilesIdealHeight: CGFloat { Zoom.pt(180) }
    static var commitFilesMaxHeight: CGFloat { Zoom.pt(280) }
    static var commitFilesMinWidth: CGFloat { Zoom.pt(220) }
    static var commitFilesIdealWidth: CGFloat { Zoom.pt(320) }
    static var commitFilesMaxWidth: CGFloat { Zoom.pt(400) }
    /// Width from which the commit Info tab puts metadata beside the message.
    static var commitInfoTwoColumnWidth: CGFloat { Zoom.pt(760) }
    static var commitInfoMetadataWidth: CGFloat { Zoom.pt(360) }
    static var commitHeaderHeight: CGFloat { Zoom.pt(36) }
    /// Bar on top of a file list, a diff or a file preview.
    static var paneHeaderHeight: CGFloat { Zoom.pt(32) }
    static var paneFieldHeight: CGFloat { Zoom.pt(24) }
    /// Room the folder beside a file name needs to say anything.
    static var fileDetailMinWidth: CGFloat { Zoom.pt(48) }
    static var commitSummaryMinWidth: CGFloat { Zoom.pt(160) }
    static var diffStatBarWidth: CGFloat { Zoom.pt(120) }
    static var headerIconWidth: CGFloat { Zoom.pt(24) }
    static var headerIconHeight: CGFloat { Zoom.pt(20) }
    static var commitDiffMinHeight: CGFloat { Zoom.pt(240) }
    static var commitEditorMinHeight: CGFloat { Zoom.pt(72) }
    static var commitEditorMaxHeight: CGFloat { Zoom.pt(120) }

    // Sheets and windows (layout-grid rule: 360, 480, or 640 wide)
    static var compactSheetWidth: CGFloat { Zoom.pt(360) }
    static var toastWidth: CGFloat { Zoom.pt(392) }
    static var toastIconBadgeSize: CGFloat { Zoom.pt(28) }
    static var toastCloseButtonSize: CGFloat { Zoom.pt(24) }
    static var sheetIconBadgeSize: CGFloat { Zoom.pt(36) }
    /// Text fields and pop-ups at the end of a `SheetRow`.
    static var sheetFieldWidth: CGFloat { Zoom.pt(240) }
    static var sheetWidth: CGFloat { Zoom.pt(480) }
    static var wideSheetWidth: CGFloat { Zoom.pt(640) }
    static var settingsWindowWidth: CGFloat { Zoom.pt(720) }
    static var settingsWindowHeight: CGFloat { Zoom.pt(520) }
    static var settingsSidebarWidth: CGFloat { Zoom.pt(200) }
    static var settingsIconBadgeSize: CGFloat { Zoom.pt(20) }
    /// About and Report a Bug, pinned under the settings sidebar list.
    static var settingsFooterHeight: CGFloat { Zoom.pt(80) }
    static var aboutIconSize: CGFloat { Zoom.pt(64) }
    /// The app icon at the top of the welcome page, like Xcode's welcome window.
    static var welcomeIconSize: CGFloat { Zoom.pt(96) }
    /// Space the system puts around the content of a grouped Form row.
    static var settingsRowInset: CGFloat { Zoom.pt(10) }
    /// Height of a list inside a sheet, such as New Tab's repositories.
    static var sheetListHeight: CGFloat { Zoom.pt(320) }
    /// The welcome dialog's list: taller rows than the New Tab sheet's, so more height.
    static var welcomeListHeight: CGFloat { Zoom.pt(400) }
    static var previewSidebarWidth: CGFloat { Zoom.pt(156) }

    // Pull request page
    static var pullRequestSideWidth: CGFloat { Zoom.pt(220) }
    /// Longer lines are hard to read.
    static var pullRequestTextWidth: CGFloat { Zoom.pt(800) }

    // History table columns
    static var historyRowHeight: CGFloat { Zoom.pt(28) }
    /// Width branches and tags always leave for the subject in a History row.
    static var commitSubjectMinWidth: CGFloat { Zoom.pt(160) }
    static var historyHeaderHeight: CGFloat { Zoom.pt(24) }
    static var headRowIndicatorWidth: CGFloat { Zoom.pt(3) }
    static var refBadgeIconSize: CGFloat { Zoom.pt(12) }
    static var avatarSize: CGFloat { Zoom.pt(16) }
    static var graphMinWidth: CGFloat { Zoom.pt(24) }
    static var graphMaxWidth: CGFloat { Zoom.pt(220) }
    static var authorColumnIdeal: CGFloat { Zoom.pt(148) }
    static var dateColumnIdeal: CGFloat { Zoom.pt(132) }
    static var shaColumnWidth: CGFloat { Zoom.pt(80) }

    // Diff & list metrics
    static var diffMinWidth: CGFloat { Zoom.pt(480) }
    static var diffGutterWidth: CGFloat { Zoom.pt(16) }
    static var diffLineNumberCharWidth: CGFloat { Zoom.pt(8) }
    static var diffLineNumberPadding: CGFloat { Zoom.pt(8) }
    static var statusBadgeSize: CGFloat { Zoom.pt(16) }
    static var commandLogWidth: CGFloat { Zoom.pt(760) }
    static var commandLogHeight: CGFloat { Zoom.pt(560) }
    static var commandLogOutputHeight: CGFloat { Zoom.pt(120) }
    static var commandLogTimeWidth: CGFloat { Zoom.pt(72) }
    static var commandLogNumberWidth: CGFloat { Zoom.pt(72) }
    static var commandLogExitWidth: CGFloat { Zoom.pt(40) }

    // Askpass modal input
    static var askpassFieldWidth: CGFloat { Zoom.pt(300) }
    static var askpassFieldHeight: CGFloat { Zoom.pt(24) }

    // Commit search suggestions
    static var searchSuggestionRow: CGFloat { Zoom.pt(24) }
}
