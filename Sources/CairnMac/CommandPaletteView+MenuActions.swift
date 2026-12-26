import AppKit
import GitCore

/// Menu commands the palette also offers, so every repository command is one search away
/// (`CairnMacApp.swift` menus). Not in C#, whose palette has fifteen commands.
extension CommandPaletteView {
    func menuActions(_ model: RepoModel) -> [PaletteItem] {
        let launcher = launcher
        func item(_ id: String, _ title: String, _ keywords: String, _ icon: String,
                  _ action: @escaping @MainActor () -> Void) -> PaletteItem {
            PaletteItem(id: "menu:\(id)", section: "Actions", title: title, subtitle: keywords, icon: icon,
                        action: action)
        }
        func task(_ work: @escaping @MainActor () async -> Void) -> @MainActor () -> Void {
            { Task { await work() } }
        }

        var list = [
            item("history", "Go to History", "page commits graph", "point.3.connected.trianglepath.dotted") {
                model.showPage(.allBranches)
            },
            item("localChanges", "Go to Local Changes", "page working copy status", "square.and.pencil") {
                model.showPage(.localChanges)
            },
            item("stashes", "Go to Stashes", "page stash", "tray.full") { model.showPage(.stashes) },
            item("focusCommit", "Focus Commit Message", "commit message", "text.cursor") {
                model.requestFocusCommitMessage()
            },
            item("commitAutoStage", "Commit with Auto-Stage", "commit stage all", "checkmark.circle",
                 task { await model.commitFromShortcut(autoStage: true, push: false) }),
            item("commitPush", "Commit and Push", "commit push", "arrow.up.circle",
                 task { await model.commitFromShortcut(autoStage: false, push: true) }),
            item("repoSettings", "Repository Settings…", "config identity gpg proxy", "gearshape") {
                launcher.requestRepositorySettings()
            },
            item("statistics", "Statistics…", "stats authors chart", "chart.bar") { model.requestStatistics() },
            item("commandLog", "Command Log", "git log output debug", "terminal") { model.requestCommandLog() },
            item("assumeUnchanged", "Assume-Unchanged Files…", "ignore skip", "eye.slash") {
                model.requestAssumeUnchanged()
            },
            item("reload", "Reload", "refresh", "arrow.clockwise", task { await model.reload() }),
            item("finder", "Show in Finder", "reveal folder", "folder") {
                if let url = model.url { NSWorkspace.shared.open(url) }
            },
            item("terminal", "Open in Terminal", "shell console", "apple.terminal") {
                if let url = model.url { AppSettings.shared.openInTerminal(url) }
            },
            item("openRepo", "Open Repository…", "folder add", "folder.badge.plus") {
                launcher.requestOpenRepository()
            },
            item("clone", "Clone Repository…", "clone download url", "square.and.arrow.down") {
                launcher.requestClone()
            },
            item("newTab", "New Tab…", "tab", "plus.square.on.square") { launcher.requestNewTab() },
            item("settings", "Settings…", "preferences", "gearshape.2") { launcher.requestSettings(.appearance) },
            item("updates", "Check for Updates…", "update version", "arrow.down.app") { AppUpdater.shared.check() },
            item("reportBug", "Report a Bug…", "issue feedback", "ladybug") { launcher.requestSettings(.reportBug) },
        ]

        let editor = AppSettings.shared.value.editor
        if !editor.isEmpty {
            list.append(item("editor", "Open in \(editor)", "editor code", "chevron.left.forwardslash.chevron.right") {
                if let url = model.url { AppSettings.shared.openInEditor(url) }
            })
        }

        if !model.gitFlow.isValid {
            list.append(item("flowInit", "Git Flow: Initialize…", "gitflow", "arrow.triangle.branch") {
                model.requestGitFlowInit()
            })
        } else {
            for type in GitFlowBranchType.allCases {
                list.append(item("flowStart:\(type.rawValue)", "Git Flow: Start \(type.title)…", "gitflow",
                                 "arrow.triangle.branch") { model.requestGitFlowStart(type) })
            }
            if let current = model.currentBranch, let type = model.gitFlow.branchType(for: current.name) {
                list.append(item("flowFinish", "Git Flow: Finish \(type.title) \"\(current.name)\"…", "gitflow",
                                 "flag.checkered") { model.requestGitFlowFinish(current, type: type) })
            }
        }

        list.append(item("lfsInstall", "Git LFS: Install Hooks", "lfs large files enable set up", "externaldrive",
                         task { await model.installLFSHooks() }))
        if model.isLFSEnabled {
            list.append(item("lfsTrack", "Git LFS: Track Pattern…", "lfs large files", "externaldrive") {
                model.requestLFSTrack()
            })
            list.append(item("lfsPrune", "Git LFS: Prune", "lfs large files", "externaldrive",
                             task { await model.runLFSAction { url, _ in try await LFSCommand.prune(in: url) } }))
            if !model.remotes.isEmpty {
                list.append(item("lfsLocks", "Git LFS: Locks…", "lfs lock", "lock") { model.requestLFSLocks() })
                list.append(item("lfsFetch", "Git LFS: Fetch", "lfs large files", "externaldrive",
                                 task { await model.runLFSAction { try await LFSCommand.fetch(remote: $1, in: $0) } }))
                list.append(item("lfsPull", "Git LFS: Pull", "lfs large files", "externaldrive",
                                 task { await model.runLFSAction { try await LFSCommand.pull(remote: $1, in: $0) } }))
                list.append(item("lfsPush", "Git LFS: Push", "lfs large files", "externaldrive",
                                 task { await model.runLFSAction { try await LFSCommand.push(remote: $1, in: $0) } }))
            }
        }

        if model.bisectState == nil {
            list.append(item("bisectStart", "Bisect: Start", "bisect find bug", "scissors",
                             task { await model.startBisect() }))
        } else {
            list.append(item("bisectGood", "Bisect: Mark Good", "bisect", "hand.thumbsup",
                             task { await model.bisectGood() }))
            list.append(item("bisectBad", "Bisect: Mark Bad", "bisect", "hand.thumbsdown",
                             task { await model.bisectBad() }))
            list.append(item("bisectSkip", "Bisect: Skip", "bisect", "forward", task { await model.bisectSkip() }))
            list.append(item("bisectReset", "Bisect: Reset", "bisect stop", "xmark.circle",
                             task { await model.bisectReset() }))
        }
        return list
    }
}
