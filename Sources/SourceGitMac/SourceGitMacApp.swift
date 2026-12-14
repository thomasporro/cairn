import AppKit
import Foundation
import GitCore
import SwiftUI

struct OpenRepositoryActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

struct ShowLocalChangesActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

struct ShowHistoryActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

struct ShowStashesActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

struct FocusCommitMessageActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

struct FetchActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

struct PullActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

struct PushActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

struct NewBranchActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

struct SearchCommitsActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

struct AddRemoteActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

struct StashActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

struct CloseTabActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

struct CommandPaletteActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

struct CloneActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

extension FocusedValues {
    var openRepositoryAction: (() -> Void)? {
        get { self[OpenRepositoryActionKey.self] }
        set { self[OpenRepositoryActionKey.self] = newValue }
    }

    var showLocalChangesAction: (() -> Void)? {
        get { self[ShowLocalChangesActionKey.self] }
        set { self[ShowLocalChangesActionKey.self] = newValue }
    }

    var showHistoryAction: (() -> Void)? {
        get { self[ShowHistoryActionKey.self] }
        set { self[ShowHistoryActionKey.self] = newValue }
    }

    var showStashesAction: (() -> Void)? {
        get { self[ShowStashesActionKey.self] }
        set { self[ShowStashesActionKey.self] = newValue }
    }

    var focusCommitMessageAction: (() -> Void)? {
        get { self[FocusCommitMessageActionKey.self] }
        set { self[FocusCommitMessageActionKey.self] = newValue }
    }

    var fetchAction: (() -> Void)? {
        get { self[FetchActionKey.self] }
        set { self[FetchActionKey.self] = newValue }
    }

    var pullAction: (() -> Void)? {
        get { self[PullActionKey.self] }
        set { self[PullActionKey.self] = newValue }
    }

    var pushAction: (() -> Void)? {
        get { self[PushActionKey.self] }
        set { self[PushActionKey.self] = newValue }
    }

    var newBranchAction: (() -> Void)? {
        get { self[NewBranchActionKey.self] }
        set { self[NewBranchActionKey.self] = newValue }
    }

    var searchCommitsAction: (() -> Void)? {
        get { self[SearchCommitsActionKey.self] }
        set { self[SearchCommitsActionKey.self] = newValue }
    }

    var addRemoteAction: (() -> Void)? {
        get { self[AddRemoteActionKey.self] }
        set { self[AddRemoteActionKey.self] = newValue }
    }

    var cloneAction: (() -> Void)? {
        get { self[CloneActionKey.self] }
        set { self[CloneActionKey.self] = newValue }
    }

    var commandPaletteAction: (() -> Void)? {
        get { self[CommandPaletteActionKey.self] }
        set { self[CommandPaletteActionKey.self] = newValue }
    }

    var closeTabAction: (() -> Void)? {
        get { self[CloseTabActionKey.self] }
        set { self[CloseTabActionKey.self] = newValue }
    }

    var stashAction: (() -> Void)? {
        get { self[StashActionKey.self] }
        set { self[StashActionKey.self] = newValue }
    }
}

@main
enum SourceGitLauncher {
    @MainActor
    static func main() {
        if Askpass.isAskpassInvocation() {
            let code = AskpassRunner.run(arguments: CommandLine.arguments)
            exit(code)
        }
        Git.askpassExecutablePath = Bundle.main.executablePath ?? CommandLine.arguments.first
        SourceGitMacApp.main()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Repositories open as in-window tabs (LauncherModel), not native window tabs.
        NSWindow.allowsAutomaticWindowTabbing = false
        NSApp.setActivationPolicy(.regular)
        AppSettings.shared.applyTheme()
        _ = CommandLogFeed.shared
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct SourceGitMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var launcher = LauncherModel()

    @FocusedValue(\.openRepositoryAction) private var openRepositoryAction
    @FocusedValue(\.showLocalChangesAction) private var showLocalChangesAction
    @FocusedValue(\.showHistoryAction) private var showHistoryAction
    @FocusedValue(\.showStashesAction) private var showStashesAction
    @FocusedValue(\.focusCommitMessageAction) private var focusCommitMessageAction
    @FocusedValue(\.fetchAction) private var fetchAction
    @FocusedValue(\.pullAction) private var pullAction
    @FocusedValue(\.pushAction) private var pushAction
    @FocusedValue(\.newBranchAction) private var newBranchAction
    @FocusedValue(\.searchCommitsAction) private var searchCommitsAction
    @FocusedValue(\.addRemoteAction) private var addRemoteAction
    @FocusedValue(\.stashAction) private var stashAction
    @FocusedValue(\.closeTabAction) private var closeTabAction
    @FocusedValue(\.commandPaletteAction) private var commandPaletteAction
    @FocusedValue(\.cloneAction) private var cloneAction

    var body: some Scene {
        Window("SourceGit", id: "main") {
            LauncherView(launcher: launcher)
                .themed()
                .overlay {
                    if GridOverlay.enabled {
                        GridOverlay()
                    }
                }
        }
        .defaultSize(width: Layout.windowDefaultWidth, height: Layout.windowDefaultHeight)
        .windowToolbarStyle(.unified)
        .commands {
            SidebarCommands()
            ToolbarCommands()
            CommandGroup(after: .newItem) {
                Button("Open Repository…") {
                    openRepositoryAction?()
                }
                .keyboardShortcut("l", modifiers: [.command])
                Button("Clone Repository…") {
                    cloneAction?()
                }
                .keyboardShortcut("r", modifiers: [.command])
            }
            CommandGroup(before: .newItem) {
                Button("New Tab") { launcher.newTab() }
                    .keyboardShortcut("t", modifiers: [.command])
            }
            CommandGroup(replacing: .saveItem) {
                Button("Close Tab") {
                    if let closeTabAction { closeTabAction() } else { NSApp.keyWindow?.performClose(nil) }
                }
                .keyboardShortcut("w", modifiers: [.command])
            }
            CommandGroup(after: .windowArrangement) {
                Button("Show Previous Tab") { launcher.selectPrevious() }
                    .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                Button("Show Next Tab") { launcher.selectNext() }
                    .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            }
            CommandMenu("View") {
                Button("Command Palette…") { commandPaletteAction?() }
                    .keyboardShortcut("k", modifiers: [.command])
                Button("Repository Commands…") { commandPaletteAction?() }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                Button("Switch Tab…") { commandPaletteAction?() }
                    .keyboardShortcut("p", modifiers: [.command])

                Divider()

                Button("History") { showHistoryAction?() }
                    .keyboardShortcut("1", modifiers: [.command])
                Button("Local Changes") { showLocalChangesAction?() }
                    .keyboardShortcut("2", modifiers: [.command])
                Button("Stashes") { showStashesAction?() }
                    .keyboardShortcut("3", modifiers: [.command])

                Divider()

                Button("Focus Commit Message") { focusCommitMessageAction?() }
                Button("Search Commits…") { searchCommitsAction?() }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                Button("Go to Parent Commit") { launcher.active.selectParentCommit() }
                    .keyboardShortcut(.downArrow, modifiers: [.option])
                Button("Go to Child Commit") { launcher.active.selectChildCommit() }
                    .keyboardShortcut(.upArrow, modifiers: [.option])
            }
            CommandMenu("Repository") {
                Button("Fetch…") { fetchAction?() }
                    .keyboardShortcut(.downArrow, modifiers: [.command])
                Button("Pull…") { pullAction?() }
                    .keyboardShortcut(.downArrow, modifiers: [.command, .shift])
                Button("Push…") { pushAction?() }
                    .keyboardShortcut(.upArrow, modifiers: [.command, .shift])

                Divider()

                Button("Commit with Auto-Stage") {
                    Task { await launcher.active.commitFromShortcut(autoStage: true, push: false) }
                }
                .keyboardShortcut(.return, modifiers: [.command, .shift])
                Button("Commit and Push") {
                    Task { await launcher.active.commitFromShortcut(autoStage: false, push: true) }
                }
                .keyboardShortcut(.return, modifiers: [.command, .option])

                Divider()

                Button("New Branch…") { newBranchAction?() }
                    .keyboardShortcut("b", modifiers: [.command])
                Button("Add Remote…") { addRemoteAction?() }
                Button("Stash Changes…") { stashAction?() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])

                Divider()

                Button("Repository Settings…") { launcher.active.activeSheet = .repositorySettings }
                    .disabled(launcher.active.url == nil)
                Button("Command Log") { launcher.active.activeSheet = .commandLog }
                    .disabled(launcher.active.url == nil)
                Button("Reveal in Finder") {
                    if let url = launcher.active.url { NSWorkspace.shared.open(url) }
                }
                .keyboardShortcut("e", modifiers: [.command])
                Button("Open in Terminal") {
                    if let url = launcher.active.url { AppSettings.shared.openInTerminal(url) }
                }
                .keyboardShortcut("`", modifiers: [.control])
                .disabled(launcher.active.url == nil)
                Button(AppSettings.shared.value.editor.isEmpty ? "Open in Editor" : "Open in \(AppSettings.shared.value.editor)") {
                    if let url = launcher.active.url { AppSettings.shared.openInEditor(url) }
                }
                .disabled(launcher.active.url == nil || AppSettings.shared.value.editor.isEmpty)
                Button("Reload") {
                    Task { await launcher.active.reload() }
                }
                .keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(NSF5FunctionKey)!)), modifiers: [])
            }
        }

        Settings {
            SettingsView(model: launcher.active)
                .themed()
        }
        .windowResizability(.contentSize)
    }
}
