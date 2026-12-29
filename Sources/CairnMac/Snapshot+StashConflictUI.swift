import AppKit
import GitCore

/// The stash conflict flow by its real controls: the Checkout sheet, the Local Changes banner, the conflict
/// card and the confirmation alerts. SwiftUI buttons are pressed through accessibility, as VoiceOver would,
/// and alert buttons are clicked, so it runs behind the user's windows.
extension Snapshot {
    static func checkStashConflictUI(model: RepoModel, window: NSWindow) async {
        let url = stashConflictRepoURL
        let branchTheme = "let accent = \"graphite\"\nlet sizes = [10, 12, 14, 18]\n"
        let stashTheme = "let accent = \"ocean\"\nlet sizes = [11, 13, 16]\n"
        func report(_ name: String, _ failure: String?) { SnapshotChecks.report("stash conflict UI: \(name)", failure) }
        func theme() -> String { (try? String(contentsOf: url.appendingPathComponent("Theme.swift"), encoding: .utf8)) ?? "" }
        func stashCount() async -> Int { ((try? await StashList.load(in: url)) ?? []).count }
        func banner() -> String {
            if UIDriver.button("Drop Stash", in: window) != nil { return "resolved" }
            if UIDriver.button("Cancel Reapply…", in: window) != nil { return "conflicts" }
            return "none"
        }

        /// The bug this started from: the sheet stayed open with "Index was not unstashed."
        func checkoutWithStash() async -> String? {
            do { try await seedStashConflictRepo(at: url) } catch { return "seed: \(error)" }
            model.toasts = []
            model.openRepository(url)
            model.sidebarSelection = .allBranches
            await model.reload()
            guard let branch = model.branches.first(where: { $0.name == "feature/accent-picker" }) else { return "no branch" }
            model.activeSheet = .checkout(branch)
            guard let sheet = await UIDriver.attachedSheet(of: window) else { return "no checkout sheet" }
            guard await UIDriver.press("Checkout", in: sheet) else { return "no Checkout button" }
            for _ in 0..<50 where model.activeSheet != nil { try? await Task.sleep(for: .milliseconds(100)) }
            try? await Task.sleep(for: .seconds(0.8))
            for _ in 0..<30 where banner() != "conflicts" { try? await Task.sleep(for: .milliseconds(100)) }
            let toast = model.toasts.contains { $0.title == "Local Changes Reapplied with Conflicts" }
            let ok = model.activeSheet == nil && model.sidebarSelection == .localChanges && toast
                && model.currentBranch?.name == "feature/accent-picker" && model.hasConflicts
                && model.stashConflict != nil && banner() == "conflicts"
            return ok ? nil : "sheet \(model.activeSheet != nil), page \(model.sidebarSelection), toast \(toast), branch \(model.currentBranch?.name ?? "-"), banner \(banner())"
        }

        /// Git and the reload after a button run in the background: waits up to 5 s for `done`.
        func waitFor(_ done: () async -> Bool) async -> Bool {
            for _ in 0..<50 {
                await model.reload()
                if await done() { return true }
                try? await Task.sleep(for: .milliseconds(100))
            }
            return false
        }

        func selectConflict() async -> Bool {
            guard let change = model.unstaged.first(where: { $0.path == "Theme.swift" && $0.isConflicted }) else { return false }
            model.selectUnstaged([change.id])
            try? await Task.sleep(for: .seconds(0.8))
            return true
        }

        // 1. Checkout sheet.
        let checkout = await checkoutWithStash()
        report("Checkout with Stash and Reapply closes the sheet and shows the conflict", checkout)
        guard checkout == nil else { return }

        // 2. Cancel Reapply, then change one's mind.
        var answered = await UIDriver.press("Cancel Reapply…", in: window)
            ? await UIDriver.answerAlert("Keep Resolving", on: window) : false
        await model.reload()
        report("Keep Resolving changes nothing", answered && model.hasConflicts && theme().contains("<<<<<<<")
            && model.stashConflict != nil ? nil : "answered \(answered), conflicts \(model.hasConflicts)")

        // 3. Cancel Reapply for real.
        answered = await UIDriver.press("Cancel Reapply…", in: window)
            ? await UIDriver.answerAlert("Cancel Reapply", on: window) : false
        _ = await waitFor { theme() == branchTheme && banner() == "none" }
        let notes = FileManager.default.fileExists(atPath: url.appendingPathComponent("Notes.md").path)
        let stashes = await stashCount()
        report("Cancel Reapply leaves the clean branch and keeps the stash",
               answered && theme() == branchTheme && !notes && stashes == 1 && !model.hasConflicts
                   && model.stashConflict == nil && banner() == "none"
                   ? nil : "answered \(answered), theme \(theme().debugDescription), notes \(notes), stashes \(stashes), banner \(banner())")

        // 4. Resolve with Use Your Changes, then Drop Stash.
        if let failure = await checkoutWithStash() { return report("Use Your Changes, then Drop Stash", failure) }
        let selected = await selectConflict()
        let usedMine = selected ? await UIDriver.press("Use Your Changes", in: window) : false
        let resolved = usedMine ? await waitFor {
            theme() == stashTheme && !model.hasConflicts && model.staged.contains { $0.path == "Theme.swift" } && banner() == "resolved"
        } : false
        var dropped = false
        if resolved, await UIDriver.press("Drop Stash", in: window) {
            dropped = await UIDriver.answerAlert("Drop Stash", on: window)
        }
        // Long enough for the reload after the drop; a banner still up after that is stale.
        for _ in 0..<30 where banner() != "none" { try? await Task.sleep(for: .milliseconds(100)) }
        let left = await stashCount()
        report("Use Your Changes, then Drop Stash", dropped && left == 0 && model.stashConflict == nil && banner() == "none"
            ? nil : "selected \(selected), used \(usedMine), resolved \(resolved), dropped \(dropped), stashes \(left), banner \(banner())")

        // 5. Resolve with Use Branch, then keep the stash.
        if let failure = await checkoutWithStash() { return report("Use Branch, then Keep Stash", failure) }
        let usedBranch = await selectConflict() ? await UIDriver.press("Use Branch", in: window) : false
        _ = await waitFor { banner() == "resolved" }
        let keptBanner = banner()
        let closed = await UIDriver.press("Keep Stash", in: window)
        await model.reload()
        let kept = await stashCount()
        report("Use Branch, then Keep Stash", usedBranch && theme() == branchTheme && keptBanner == "resolved" && closed
            && kept == 1 && model.uiState.stashConflict == nil && banner() == "none"
            ? nil : "used \(usedBranch), banner before \(keptBanner), closed \(closed), stashes \(kept), banner \(banner())")
    }
}

/// Presses controls the way an assistive app does, so no window has to come forward.
@MainActor
enum UIDriver {
    /// By selector, since SwiftUI's elements are private classes that only answer the informal protocol.
    private static func value(_ key: String, of element: NSObject) -> Any? {
        element.responds(to: Selector(key)) ? element.value(forKey: key) : nil
    }

    static func button(_ title: String, in window: NSWindow) -> NSObject? {
        var stack: [Any] = [window]
        var visited = 0
        while let next = stack.popLast(), visited < 50_000 {
            visited += 1
            guard let element = next as? NSObject else { continue }
            if value("accessibilityRole", of: element) as? String == NSAccessibility.Role.button.rawValue,
               value("accessibilityLabel", of: element) as? String == title || value("accessibilityTitle", of: element) as? String == title {
                return element
            }
            stack.append(contentsOf: value("accessibilityChildren", of: element) as? [Any] ?? [])
        }
        return nil
    }

    static func press(_ title: String, in window: NSWindow) async -> Bool {
        let selector = #selector(NSAccessibilityProtocol.accessibilityPerformPress)
        guard let button = button(title, in: window), button.responds(to: selector) else { return false }
        _ = button.perform(selector)
        try? await Task.sleep(for: .seconds(0.8))
        return true
    }

    static func attachedSheet(of window: NSWindow) async -> NSWindow? {
        for _ in 0..<30 {
            if let sheet = window.attachedSheet { return sheet }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }

    /// Clicks `title` in the alert attached to `window` and waits for the action it starts.
    static func answerAlert(_ title: String, on window: NSWindow) async -> Bool {
        guard let alert = await attachedSheet(of: window) else { return false }
        func buttons(in view: NSView?) -> [NSButton] {
            guard let view else { return [] }
            return ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap(buttons)
        }
        guard let button = buttons(in: alert.contentView).first(where: { $0.title == title }) else { return false }
        button.performClick(nil)
        try? await Task.sleep(for: .seconds(1.2))
        return window.attachedSheet == nil
    }
}
