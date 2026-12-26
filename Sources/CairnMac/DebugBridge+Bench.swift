import AppKit
import Foundation
import GitCore

/// Timing probes behind the debug bridge's `bench` command, used by `tools/bench-ui.sh`.
/// Times are wall-clock ms on the main actor, until the main thread is idle again (the frame is drawn).
@MainActor
extension DebugBridge {
    static func bench(_ action: String, count: Int?, launcher: LauncherModel) async -> DebugBridgeResponse {
        switch action {
        case "reset":
            PerfProbe.shared.start()
            PerfProbe.shared.reset()
            return .success(message: json(["ok": 1]))
        case "report":
            return .success(message: json(PerfProbe.shared.report()))
        case "settle":
            return .success(message: json(["settleMs": await settle()]))
        case "idle":
            // CPU time over `count` seconds with nothing to do, the probe paused.
            PerfProbe.shared.isPaused = true
            let before = PerfProbe.cpuMs()
            try? await Task.sleep(for: .seconds(count ?? 10))
            let used = PerfProbe.cpuMs() - before
            PerfProbe.shared.isPaused = false
            return .success(message: json(["cpuMs": used]))
        case let action where action.hasPrefix("scroll_frames:"):
            // Scrolls History by that many points per 120 Hz frame: main-thread CPU of each frame, with what SwiftUI does after it.
            return await scrollFrames(count ?? 300, step: Double(action.dropFirst(14)) ?? 40, window: launcher.mainWindow)
        case "step_commits":
            return await stepCommits(count ?? 30, repo: launcher.active)
        case "scroll_history":
            return scrollHistory(count ?? 200, window: launcher.mainWindow)
        case "context_menu":
            // `count` is offset * 100 + list: the click is `offset` points lower than the first row's middle.
            return await contextMenu(list: (count ?? 0) % 100, offset: (count ?? 0) / 100, window: launcher.mainWindow)
        case let action where action.hasPrefix("context_menu:"):
            // The same, that many points from the list's leading edge: on a badge of a History row.
            return await contextMenu(
                list: (count ?? 0) % 100, offset: (count ?? 0) / 100, x: Double(action.dropFirst(13)), window: launcher.mainWindow
            )
        case let action where action.hasPrefix("press_key:"):
            // ⌘ with that key ("press_key:+"; `count` 1 adds ⇧) through the event queue, as when typed. Answers with the zoom.
            var key = String(action.dropFirst(10))
            let codes: [String: UInt16] = ["=": 24, "+": 24, "-": 27, "_": 27, "0": 29]
            // A keyboard without that key, such as an Italian one for =, has another in the menu. Only then ask KeyLayout:
            // on a US keyboard the check must not depend on what it tests.
            let physical = CGEvent(keyboardEventSource: nil, virtualKey: codes[key] ?? 0, keyDown: true)
                .flatMap(NSEvent.init(cgEvent:))?.charactersIgnoringModifiers
            if physical != key, let first = key.first { key = String(KeyLayout.resolve(first).0) }
            let flags: NSEvent.ModifierFlags = count == 1 ? [.command, .shift] : .command
            guard let window = launcher.mainWindow, let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
                isARepeat: false, keyCode: codes[key] ?? 0
            ) else { return .failure("No key event for \(key).") }
            NSApp.postEvent(event, atStart: false)
            try? await Task.sleep(for: .milliseconds(50))
            return .success(message: json(["settleMs": await settle(), "zoom": AppSettings.shared.value.uiZoom]))
        case "commands":
            // Git processes run so far and the time they took: what a refresh costs outside the app.
            let entries = CommandLog.shared.entries()
            return .success(message: json([
                "count": Double((entries.last?.id ?? -1) + 1),
                "ms": entries.reduce(0) { $0 + $1.duration } * 1000,
            ]))
        case "cpu":
            return .success(message: json(["cpuMs": PerfProbe.cpuMs(), "rssMB": PerfProbe.shared.report()["rssMB"] ?? 0]))
        case "load_more":
            for _ in 0..<(count ?? 1) { await launcher.active.loadMoreCommits() }
            return .success(message: json(["commits": Double(launcher.active.commits.count), "settleMs": await settle()]))
        case "reload":
            var times: [Double] = []
            for _ in 0..<(count ?? 1) {
                let start = Date()
                await launcher.active.reload()
                times.append(Date().timeIntervalSince(start) * 1000 + (await settle()))
            }
            return .success(message: json(stats(times)))
        case "select_unmerged":
            // Commits outside the current branch highlight their own line in the graph.
            var times: [Double] = []
            for commit in launcher.active.commits.filter({ !$0.isMerged }).prefix(count ?? 10) {
                launcher.active.click(commit, .only)
                times.append(await settle())
            }
            return .success(message: json(stats(times)))
        case "click_history", "arrow_down":
            // A real click on the first row of History, or a Down key: shows where the keyboard focus is, by the row it selects.
            guard let window = launcher.mainWindow else { return .failure("No main window.") }
            if action == "arrow_down" { pressDown(in: window) } else { clickHistory(in: window) }
            _ = await settle()
            let row = launcher.active.selectedCommit.flatMap { launcher.active.commitIndexByID[$0] } ?? -1
            return .success(message: json(["row": Double(row)]))
        case let action where action.hasPrefix("press_history") || action.hasPrefix("press_row"):
            // Presses the mouse on a row, holds it 100 ms and lets go: when it gets selected, and when the window is quiet again.
            // `:command`, `:shift` and `:double` are the other clicks.
            guard let window = launcher.mainWindow else { return .failure("No main window.") }
            return await pressRow(count ?? 0, isTable: action.hasPrefix("press_row"), how: String(action.drop { $0 != ":" }.dropFirst()), repo: launcher.active, in: window)
        case "divider":
            // Height of History above the commit; `count` moves the divider there first, like a drag.
            guard let split = historySplit(in: launcher.mainWindow) else {
                return .failure("No divider under History.")
            }
            if let count { split.setPosition(CGFloat(count), ofDividerAt: 0) }
            return .success(message: json(["position": split.arrangedSubviews[0].frame.height]))
        case "palette_blame":
            // ⌘K's Blame step: lists every tracked file once they load.
            launcher.sheet = .palette(step: .blame)
            return .success(message: json(["ok": 1]))
        case let action where action.hasPrefix("type:") || action.hasPrefix("set:"):
            // Types into the focused field of the attached sheet, like a key press, then waits for the frame.
            // `set:` replaces the whole field instead.
            guard let editor = launcher.mainWindow?.attachedSheet?.firstResponder as? NSTextView else {
                return .failure("No focused text field in a sheet.")
            }
            let replaceAll = action.hasPrefix("set:")
            let text = String(action.drop { $0 != ":" }.dropFirst())
            let start = Date()
            editor.insertText(text, replacementRange: replaceAll ? NSRange(location: 0, length: editor.string.utf16.count) : editor.selectedRange())
            let ms = Date().timeIntervalSince(start) * 1000 + (await settle())
            return .success(message: json(["ms": ms]))
        default:
            return .failure("Unknown bench action: \(action)")
        }
    }

    /// Waits until the main thread has been idle for ~50 ms and `ready` holds; returns ms until it last did work.
    static func settle(timeout: Double = 15_000, until ready: () -> Bool = { true }) async -> Double {
        let start = Date()
        var lastBusy = start
        var quiet = 0
        while Date().timeIntervalSince(start) * 1000 < timeout {
            let hop = Date()
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                DispatchQueue.main.async { c.resume() }
            }
            let hopMs = Date().timeIntervalSince(hop) * 1000
            if hopMs < 4, ready() {
                quiet += 1
                if quiet >= 6 { return lastBusy.timeIntervalSince(start) * 1000 }
            } else {
                quiet = 0
                lastBusy = Date()
            }
            try? await Task.sleep(for: .milliseconds(8))
        }
        return timeout
    }

    /// Like the Down arrow in History: selects the next row and waits for the detail pane to load.
    private static func stepCommits(_ count: Int, repo: RepoModel) async -> DebugBridgeResponse {
        var times: [Double] = []
        for _ in 0..<count {
            let rows = repo.historyRows
            guard !rows.isEmpty else { break }
            let current = repo.selectedCommit.flatMap { repo.commitIndexByID[$0] } ?? -1
            let next = min(current + 1, rows.count - 1)
            repo.click(rows[next], .only)
            times.append(await settle { repo.loadedCommitKey == repo.selectedCommitKey })
        }
        return .success(message: json(stats(times)))
    }

    /// Scrolls the tallest scroll view (History) by `count` steps of 120 pt, drawing each frame.
    private static func scrollHistory(_ count: Int, window: NSWindow?) -> DebugBridgeResponse {
        guard let window, let root = window.contentView else { return .failure("No main window.") }
        var scrollViews: [NSScrollView] = []
        func collect(_ view: NSView) {
            if let s = view as? NSScrollView { scrollViews.append(s) }
            view.subviews.forEach(collect)
        }
        collect(root)
        guard let scroll = scrollViews.max(by: {
            ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0)
        }) else { return .failure("No scroll view.") }
        let clip = scroll.contentView
        var times: [Double] = []
        for i in 0..<count {
            let start = Date()
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: CGFloat(i + 1) * 120))
            scroll.reflectScrolledClipView(clip)
            root.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            CATransaction.flush()
            times.append(Date().timeIntervalSince(start) * 1000)
        }
        clip.scroll(to: .zero)
        scroll.reflectScrolledClipView(clip)
        var result = stats(times)
        result["documentHeight"] = Double(scroll.documentView?.frame.height ?? 0)
        return .success(message: json(result))
    }

    private static func scrollFrames(_ count: Int, step: Double, window: NSWindow?) async -> DebugBridgeResponse {
        func list(_ view: NSView) -> NSScrollView? { view as? NSScrollView ?? view.subviews.lazy.compactMap(list).first }
        guard let scroll = historySplit(in: window).flatMap({ list($0.arrangedSubviews[0]) }) else { return .failure("No History.") }
        func cpu() -> Double {
            var t = timespec()
            clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t)
            return Double(t.tv_sec) * 1000 + Double(t.tv_nsec) / 1_000_000
        }
        let clip = scroll.contentView
        var times: [Double] = []
        var next = ProcessInfo.processInfo.systemUptime
        for i in 1...max(count, 1) {
            let before = cpu()
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: Double(i) * step))
            scroll.reflectScrolledClipView(clip)
            next = max(next + 1 / 120, ProcessInfo.processInfo.systemUptime + 0.002)
            try? await Task.sleep(for: .seconds(next - ProcessInfo.processInfo.systemUptime))
            times.append(cpu() - before)
        }
        clip.scroll(to: .zero)
        scroll.reflectScrolledClipView(clip)
        var result = stats(times)
        result["over8"] = Double(times.count { $0 > 8.3 })
        result["over16"] = Double(times.count { $0 > 16.6 })
        return .success(message: json(result))
    }

    /// History above the commit; nil on another page, or with the two side by side.
    private static func historySplit(in window: NSWindow?) -> NSSplitView? {
        window?.contentView.flatMap { RecentPanesView.split(in: $0, isVertical: false) }
    }

    private static func pressDown(in window: NSWindow) {
        let key = String(UnicodeScalar(NSDownArrowFunctionKey)!)
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: [.function, .numericPad],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: 125
            ) else { continue }
            window.sendEvent(event)
        }
    }

    private static func clickHistory(in window: NSWindow) {
        func list(_ view: NSView) -> NSScrollView? { view as? NSScrollView ?? view.subviews.lazy.compactMap(list).first }
        guard let list = historySplit(in: window).flatMap({ list($0.arrangedSubviews[0]) }) else { return }
        let frame = list.convert(list.bounds, to: nil)
        let point = NSPoint(x: frame.midX, y: frame.maxY - list.contentInsets.top - 12)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0
            ) else { continue }
            window.sendEvent(event)
        }
    }

    /// Titles of the context menu of a row (24 pt each) of the `list`-th scroll view, left to right.
    private static func pressRow(_ row: Int, isTable: Bool, how: String, repo: RepoModel, in window: NSWindow) async -> DebugBridgeResponse {
        func collect(_ view: NSView) -> [NSScrollView] {
            (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(collect)
        }
        let lists = window.contentView.map(collect) ?? []
        let point: NSPoint
        var isHighlighted: @MainActor @Sendable () -> Bool = { false }
        if isTable {
            // Tables from left to right, the sidebar first; `row` is table * 1000 + row.
            let tables = lists.compactMap { $0.documentView as? NSTableView }.sorted {
                let (a, b) = ($0.convert($0.visibleRect, to: nil), $1.convert($1.visibleRect, to: nil))
                return (a.minX, -a.maxY) < (b.minX, -b.maxY)
            }
            let (index, row) = row.quotientAndRemainder(dividingBy: 1000)
            guard tables.indices.contains(index), row < tables[index].numberOfRows else { return .failure("No such row.") }
            let rect = tables[index].rect(ofRow: row)
            isHighlighted = { [table = tables[index]] in table.isRowSelected(row) }
            point = tables[index].convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        } else {
            guard let list = historySplit(in: window).flatMap({ collect($0.arrangedSubviews[0]).first }) else { return .failure("No History.") }
            let area = list.convert(list.bounds, to: nil)
            point = NSPoint(x: area.midX, y: area.maxY - list.contentInsets.top - (CGFloat(row) + 0.5) * Layout.historyRowHeight)
        }
        final class Times: @unchecked Sendable { var selected = 0.0, highlighted = 0.0, drawn = 0.0 }
        let times = Times()
        let start = ProcessInfo.processInfo.systemUptime
        withObservationTracking {
            _ = (repo.selectedUnstaged, repo.selectedStaged, repo.selectedCommit, repo.selectedCommitFile, repo.sidebarSelection)
        } onChange: { times.selected = (ProcessInfo.processInfo.systemUptime - start) * 1000 }
        let modifiers: NSEvent.ModifierFlags = how == "command" ? .command : how == "shift" ? .shift : []
        func post(_ type: NSEvent.EventType, click: Int = 1) {
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: click, pressure: type == .leftMouseDown ? 1 : 0
            ).map { NSApp.postEvent($0, atStart: false) }
        }
        // From the run loop's timer, because a table tracks the mouse in a loop of its own.
        let release = Timer(timeInterval: 0.1, repeats: false) { _ in MainActor.assumeIsolated {
                post(.leftMouseUp)
                if how == "double" { post(.leftMouseDown, click: 2); post(.leftMouseUp, click: 2) }
            } }
        RunLoop.main.add(release, forMode: .common)
        let highlight = isHighlighted
        // A table highlights the row on press, but changes the selection on release.
        let watch = Timer(timeInterval: 0.002, repeats: true) { _ in
            MainActor.assumeIsolated {
                if times.highlighted == 0, highlight() { times.highlighted = (ProcessInfo.processInfo.systemUptime - start) * 1000 }
            }
        }
        RunLoop.main.add(watch, forMode: .common)
        defer { watch.invalidate() }
        post(.leftMouseDown)
        while ProcessInfo.processInfo.systemUptime - start < 1, times.selected == 0 { try? await Task.sleep(for: .milliseconds(5)) }
        CATransaction.flush()
        times.drawn = (ProcessInfo.processInfo.systemUptime - start) * 1000
        _ = await settle { isTable || repo.loadedCommitKey == repo.selectedCommitKey }
        let quiet = (ProcessInfo.processInfo.systemUptime - start) * 1000
        return .success(message: json([
            "highlighted": times.highlighted, "selected": times.selected, "drawn": times.drawn, "quiet": quiet,
            "commits": Double(repo.selectedBatch?.commits.count ?? (repo.selectedCommit == nil ? 0 : 1)),
            "files": Double(repo.selectedUnstaged.count), "sheet": repo.activeSheet == nil ? 0 : 1,
        ]))
    }

    private static func contextMenu(list: Int, offset: Int, x: Double? = nil, window: NSWindow?) async -> DebugBridgeResponse {
        guard let window, let root = window.contentView else { return .failure("No main window.") }
        var scrollViews: [NSScrollView] = []
        func collect(_ view: NSView) {
            if let s = view as? NSScrollView, !s.isHidden, s.frame.height > 40 { scrollViews.append(s) }
            view.subviews.forEach(collect)
        }
        collect(root)
        let frames = scrollViews.map { $0.convert($0.bounds, to: nil) }
        let order = scrollViews.indices.sorted { (frames[$0].minX, -frames[$0].maxY) < (frames[$1].minX, -frames[$1].maxY) }
        guard order.indices.contains(list) else { return .failure("Only \(order.count) lists.") }
        let frame = frames[order[list]]
        let point = NSPoint(x: x.map { frame.minX + $0 } ?? frame.midX, y: frame.maxY - scrollViews[order[list]].contentInsets.top - 12 - CGFloat(offset))
        func event(_ type: NSEvent.EventType) -> NSEvent? {
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            )
        }
        // Mouse-down only: the menu opens on it, and a mouse-up in its tracking loop can choose the first item.
        // Hover first, as a real pointer does: History asks what is under it.
        // SwiftUI gets that from tracking areas, which only the real pointer triggers.
        if let moved = event(.mouseMoved) {
            func hover(_ view: NSView) {
                for area in view.trackingAreas where area.options.contains(.mouseMoved) {
                    guard let owner = area.owner as? NSResponder else { continue }
                    if let entered = NSEvent.enterExitEvent(
                        with: .mouseEntered, location: point, modifierFlags: [], timestamp: moved.timestamp,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                        trackingNumber: Int(bitPattern: ObjectIdentifier(area)), userData: nil
                    ) { owner.mouseEntered(with: entered) }
                    owner.mouseMoved(with: moved)
                }
                view.subviews.forEach(hover)
            }
            hover(root)
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard let down = event(.rightMouseDown) else { return .failure("No event.") }
        func titles(_ m: NSMenu) -> [String] {
            // A disabled item is "~Title", one whose icon macOS hides "○Title".
            m.items.map { item in
                if item.isSeparatorItem { return "-" }
                var title = item.isEnabled ? item.title : "~" + item.title
                // By name, as CI builds with the macOS 26 SDK; 1 is visible.
                if #available(macOS 27, *), item.image != nil, item.value(forKey: "preferredImageVisibility") as? Int != 1 { title = "○" + title }
                return item.submenu.map { "\(title)[\(titles($0).joined(separator: ","))]" } ?? title
            }
        }
        // The menu opens in a modal loop: read it as it starts tracking, then close it.
        final class Found: @unchecked Sendable { var titles: [String]? }
        let found = Found()
        let observer = NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil
        ) { note in
            nonisolated(unsafe) let object = note.object
            MainActor.assumeIsolated {
                guard let menu = object as? NSMenu else { return }
                if found.titles == nil { found.titles = titles(menu) }
                // Too early inside the notification; close it on the menu's own run loop turn.
                RunLoop.main.perform(inModes: [.common, .eventTracking]) { menu.cancelTrackingWithoutAnimation() }
            }
        }
        // Through the queue, which makes it `NSApp.currentEvent`. The menu blocks until it is closed.
        NSApp.postEvent(down, atStart: false)
        for _ in 0 ..< 20 where found.titles == nil { try? await Task.sleep(for: .milliseconds(25)) }
        NotificationCenter.default.removeObserver(observer)
        if let titles = found.titles { return .success(message: titles.joined(separator: "|")) }
        return .failure("No menu at the first row of list \(list).")
    }

    private static func stats(_ times: [Double]) -> [String: Double] {
        guard !times.isEmpty else { return ["n": 0] }
        let sorted = times.sorted()
        return [
            "n": Double(times.count),
            "avgMs": times.reduce(0, +) / Double(times.count),
            "p50Ms": sorted[sorted.count / 2],
            "p95Ms": sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))],
            "maxMs": sorted.last ?? 0,
        ]
    }

    private static func json(_ dict: [String: Double]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}
