import CoreGraphics

/// Shared column, sheet, and control widths on the 4 pt grid.
enum Layout {
    // Main window
    static let windowMinWidth: CGFloat = 1120
    static let windowMinHeight: CGFloat = 640
    static let windowDefaultWidth: CGFloat = 1280
    static let windowDefaultHeight: CGFloat = 800

    // Repository tab strip (S-031)
    static let tabBarHeight: CGFloat = 36
    static let tabControlHeight: CGFloat = 28
    static let tabCloseButtonSize: CGFloat = 16
    static let tabDividerHeight: CGFloat = 12
    static let paletteListHeight: CGFloat = 360

    // Blame sheet (S-033)
    static let blameSheetWidth: CGFloat = 960
    static let blameSheetHeight: CGFloat = 640
    static let blameGutterWidth: CGFloat = 280
    static let blameLineNumberWidth: CGFloat = 48
    static let blameRowHeight: CGFloat = 20

    // Conflict editor sheet (S-073)
    static let conflictSheetWidth: CGFloat = 1080
    static let conflictSheetMinHeight: CGFloat = 640
    static let conflictSheetMaxHeight: CGFloat = 960
    /// Part of the window that stays visible around the sheet.
    static let conflictSheetWindowInset: CGFloat = 120
    /// Every row has this height, so the three panes line up. Fits a mini button.
    static let conflictRowMinHeight: CGFloat = 24
    /// Fits a regular size button with air above and below.
    static let conflictHeaderHeight: CGFloat = 36
    /// Column of the tick boxes beside the lines of Mine and Theirs.
    static let conflictTickWidth: CGFloat = 28

    // File history sheet (S-034)
    static let fileHistoryListMin: CGFloat = 260
    static let fileHistoryListIdeal: CGFloat = 320
    static let fileHistoryListMax: CGFloat = 440
    static let compareRevisionMaxWidth: CGFloat = 320
    static let commitDetailTabsWidth: CGFloat = 240
    static let lfsDiffMaxWidth: CGFloat = 640
    static let imageDiffSliderWidth: CGFloat = 320
    static let cloneLogHeight: CGFloat = 120

    // Split view columns
    static let sidebarMin: CGFloat = 180
    static let sidebarIdeal: CGFloat = 208
    static let sidebarRemoteIconSize: CGFloat = 16
    static let localChangesMin: CGFloat = 260
    static let localChangesIdeal: CGFloat = 320
    static let historyMin: CGFloat = 460
    static let historyIdeal: CGFloat = 560
    static let detailMin: CGFloat = 400
    static let detailIdeal: CGFloat = 512

    // Detail split heights
    static let historySplitTopMin: CGFloat = 180
    static let historySplitTopIdeal: CGFloat = 400
    static let historySplitBottomMin: CGFloat = 260
    static let historySplitBottomIdeal: CGFloat = 400
    static let sectionListMinHeight: CGFloat = 100
    static let commitFilesMinHeight: CGFloat = 120
    static let commitFilesIdealHeight: CGFloat = 180
    static let commitFilesMaxHeight: CGFloat = 280
    static let commitFilesMinWidth: CGFloat = 220
    static let commitFilesIdealWidth: CGFloat = 320
    static let commitFilesMaxWidth: CGFloat = 400
    /// Width from which the commit Info tab puts metadata beside the message.
    static let commitInfoTwoColumnWidth: CGFloat = 760
    static let commitInfoMetadataWidth: CGFloat = 360
    static let commitHeaderHeight: CGFloat = 36
    /// Bar on top of a file list, a diff or a file preview.
    static let paneHeaderHeight: CGFloat = 32
    static let paneFieldHeight: CGFloat = 24
    /// Room the folder beside a file name needs to say anything.
    static let fileDetailMinWidth: CGFloat = 48
    static let commitSummaryMinWidth: CGFloat = 160
    static let diffStatBarWidth: CGFloat = 120
    static let headerIconWidth: CGFloat = 24
    static let headerIconHeight: CGFloat = 20
    static let commitDiffMinHeight: CGFloat = 240
    static let commitEditorMinHeight: CGFloat = 72
    static let commitEditorMaxHeight: CGFloat = 120

    // Sheets and windows (layout-grid rule: 360, 480, or 640 wide)
    static let compactSheetWidth: CGFloat = 360
    static let toastWidth: CGFloat = 392
    static let toastIconBadgeSize: CGFloat = 28
    static let toastCloseButtonSize: CGFloat = 24
    static let sheetIconBadgeSize: CGFloat = 36
    static let sheetWidth: CGFloat = 480
    static let wideSheetWidth: CGFloat = 640
    static let settingsWindowWidth: CGFloat = 720
    static let settingsWindowHeight: CGFloat = 520
    static let settingsSidebarWidth: CGFloat = 200
    static let settingsIconBadgeSize: CGFloat = 20
    /// About and Report a Bug, pinned under the settings sidebar list.
    static let settingsFooterHeight: CGFloat = 80
    static let aboutIconSize: CGFloat = 64
    /// Space the system puts around the content of a grouped Form row.
    static let settingsRowInset: CGFloat = 10
    static let welcomeMaxWidth: CGFloat = 720
    static let previewSidebarWidth: CGFloat = 156

    // History table columns
    static let historyRowHeight: CGFloat = 28
    /// Width branches and tags always leave for the subject in a History row.
    static let commitSubjectMinWidth: CGFloat = 160
    static let historyHeaderHeight: CGFloat = 24
    static let headRowIndicatorWidth: CGFloat = 3
    static let refBadgeIconSize: CGFloat = 12
    static let avatarSize: CGFloat = 16
    static let graphMinWidth: CGFloat = 24
    static let graphMaxWidth: CGFloat = 220
    static let authorColumnIdeal: CGFloat = 148
    static let dateColumnIdeal: CGFloat = 132
    static let shaColumnWidth: CGFloat = 80

    // Diff & list metrics
    static let diffMinWidth: CGFloat = 480
    static let diffGutterWidth: CGFloat = 16
    static let diffLineNumberCharWidth: CGFloat = 8
    static let diffLineNumberPadding: CGFloat = 8
    static let statusBadgeSize: CGFloat = 16
    static let welcomeIconWidth: CGFloat = 20
    static let namePromptWidth: CGFloat = 320
    static let commandLogWidth: CGFloat = 760
    static let commandLogHeight: CGFloat = 560
    static let commandLogOutputHeight: CGFloat = 120
    static let commandLogTimeWidth: CGFloat = 72
    static let commandLogNumberWidth: CGFloat = 72
    static let commandLogExitWidth: CGFloat = 40

    // Askpass modal input
    static let askpassFieldWidth: CGFloat = 300
    static let askpassFieldHeight: CGFloat = 24

    // Commit search suggestions
    static let searchSuggestionRow: CGFloat = 24
}
