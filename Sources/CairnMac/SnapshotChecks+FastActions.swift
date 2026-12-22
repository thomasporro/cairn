import AppKit
import GitCore
import SwiftUI

extension SnapshotChecks {
    /// Real keys on each list with Fast Actions. Deletes nothing: every sheet is closed again.
    /// The clipboard is put back.
    static func checkFastActions(model: RepoModel, window: NSWindow) async {
        func settle(_ seconds: Double = 0.4) async { try? await Task.sleep(for: .seconds(seconds)) }
        func tables(in view: NSView?) -> [NSTableView] {
            guard let view else { return [] }
            return (view as? NSTableView).map { [$0] } ?? view.subviews.flatMap(tables)
        }
        func views<T: NSView>(_ type: T.Type, in view: NSView?) -> [T] {
            guard let view else { return [] }
            return ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { views(type, in: $0) }
        }
        /// As NSApplication does: key equivalents of the window and the menus first, then a plain key press.
        func press(_ shortcut: Shortcut) async {
            let flags: [(EventModifiers, NSEvent.ModifierFlags)] = [
                (.command, .command), (.shift, .shift), (.option, .option), (.control, .control),
            ]
            var mods = NSEvent.ModifierFlags(flags.filter { shortcut.modifiers.contains($0.0) }.map(\.1))
            var characters = String(shortcut.key.character)
            var code: UInt16 = 0
            switch shortcut.key {
            case .delete: (characters, code) = ("\u{7F}", 51)
            case .return: code = 36
            case "b": code = 11
            case "t": code = 17
            case "o": code = 31
            case "c": code = 8
            default: (code, mods) = (120, mods.union(.function))  // F2
            }
            if mods.contains(.shift), shortcut.key != .return { characters = characters.uppercased() }
            guard let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: mods,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: mods.contains(.option) ? "ç" : characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
            ) else { return }
            let isEquivalent = mods.contains(.command)
                && (window.performKeyEquivalent(with: event) || NSApp.mainMenu?.performKeyEquivalent(with: event) == true)
            if !isEquivalent { window.sendEvent(event) }
            await settle()
        }
        func sheet() async -> String {
            let id = model.activeSheet?.id ?? "none"
            model.activeSheet = nil
            await settle()
            return String(id.prefix { $0 != ":" })
        }
        var failures: [String] = []
        func expect(_ what: String, _ seen: String, _ wanted: String) {
            if seen != wanted { failures.append("\(what): \(seen), not \(wanted)") }
        }
        func focus(_ table: NSTableView?) async {
            if let table { window.makeFirstResponder(table) } else { failures.append("no list") }
            await settle(0.2)
        }
        let board = NSPasteboard.general
        let saved = (board.pasteboardItems ?? []).map { item in
            item.types.reduce(into: [NSPasteboard.PasteboardType: Data]()) { $0[$1] = item.data(forType: $1) }
        }
        func copied(_ action: () async -> Void) async -> String {
            board.clearContents()
            await action()
            return board.string(forType: .string) ?? "nothing"
        }
        let sidebarEdge = Layout.sidebarMin
        func lists() -> [NSTableView] {
            tables(in: window.contentView).filter { $0.convert($0.bounds, to: nil).minX >= sidebarEdge && !$0.isHiddenOrHasHiddenAncestor }
                .sorted { $0.convert($0.bounds, to: nil).maxY > $1.convert($1.bounds, to: nil).maxY }
        }

        // Stashes
        await focus(lists().first)
        await press(.dropStash); expect("⌫ on a stash", await sheet(), "dropStash")
        await focus(lists().first)
        await press(.applyStash); expect("↩ on a stash", await sheet(), "applyStash")
        await focus(lists().first)
        let message = await copied { await press(.copySelected) }
        expect("⌘C on a stash", message, model.stashes.first?.subject ?? "?")
        if let field = views(NSTextField.self, in: window.contentView).first(where: \.isEditable) {
            window.makeFirstResponder(field)
            await settle(0.2)
            await press(.dropStash); expect("⌫ in a filter field", await sheet(), "none")
            await press(.newTagOnCommit); expect("⇧⌘T in a filter field", await sheet(), "none")
        } else { failures.append("no filter field") }

        // Branches
        let sidebar = tables(in: window.contentView).first { $0.convert($0.bounds, to: nil).minX < sidebarEdge }
        if let other = model.branches.first(where: { $0.isLocal && !$0.isCurrent }), let current = model.currentBranch {
            model.sidebarSelection = .branch(other.id)
            await settle()
            await focus(sidebar)
            // The seed has local changes, so a checkout asks first.
            await press(.checkoutBranch); expect("↩ on a branch", await sheet(), "checkout")
            await focus(sidebar)
            await press(.deleteBranch); expect("⌫ on a branch", await sheet(), "deleteBranches")
            await focus(sidebar)
            await press(.renameBranch); expect("F2 on a branch", await sheet(), "renameBranch")
            await focus(sidebar)
            let name = await copied { await press(.copySelected) }
            expect("⌘C on a branch", name, other.name)
            model.sidebarSelection = .branch(current.id)
            await settle()
            await focus(sidebar)
            await press(.deleteBranch); expect("⌫ on the current branch", await sheet(), "none")
        } else { failures.append("no second branch") }

        // History
        model.sidebarSelection = .allBranches
        await settle()
        if let commit = model.commits.dropFirst().first {
            model.selectedCommit = commit.id
            model.focusHistoryToken += 1
            await settle()
            await press(.newTagOnCommit); expect("⇧⌘T on a commit", await sheet(), "createTag")
            model.focusHistoryToken += 1
            await settle(0.2)
            await press(.newBranchFromCommit); expect("⇧⌘B on a commit", await sheet(), "createBranch")
            model.focusHistoryToken += 1
            await settle(0.2)
            let text = await copied { await press(.copySelected) }
            expect("⌘C on a commit", text, commit.shaAndSubject)
        }

        // Local Changes
        model.sidebarSelection = .localChanges
        await model.loadLocalChanges()
        await settle()
        if let file = model.unstaged.first(where: { !$0.isConflicted }) {
            func select() async {
                model.selectUnstaged([file.id])
                await settle(0.2)
                await focus(lists().first { $0.numberOfRows >= model.unstaged.count })
            }
            await select()
            await press(.discardSelected); expect("⌫ on a file", await sheet(), "discard")
            await select()
            await press(.discard); expect("⌘⌫ on a file", await sheet(), "discard")
            await select()
            let path = await copied { await press(.copyFullPath) }
            expect("⌥⌘C on a file", path, model.fileURL(for: file.path)?.path ?? "?")
            await select()
            await press(.stageOrUnstage)
            await settle(1)
            expect("↩ on a file", model.staged.contains { $0.path == file.path } ? "staged" : "not staged", "staged")
            await model.unstage(model.staged.filter { $0.path == file.path })
        } else { failures.append("no changed file") }

        board.clearContents()
        board.writeObjects(saved.map { types in
            let item = NSPasteboardItem()
            for (type, data) in types { item.setData(data, forType: type) }
            return item
        })
        report("fast actions work on the selected row", failures.isEmpty ? nil : failures.joined(separator: "; "))
    }
}
