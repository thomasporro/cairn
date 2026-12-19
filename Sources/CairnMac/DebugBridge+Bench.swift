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
        case "step_commits":
            return await stepCommits(count ?? 30, repo: launcher.active)
        case "scroll_history":
            return scrollHistory(count ?? 200, window: launcher.mainWindow)
        case "context_menu":
            return contextMenu(list: count ?? 0, window: launcher.mainWindow)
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

    /// Titles of the context menu of the first row of the `list`-th scroll view, left to right.
    private static func contextMenu(list: Int, window: NSWindow?) -> DebugBridgeResponse {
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
        let point = NSPoint(x: frame.midX, y: frame.maxY - 14)
        guard let event = NSEvent.mouseEvent(
            with: .rightMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ), let hit = root.hitTest(root.convert(point, from: nil)) else { return .failure("No view at the first row.") }
        var view: NSView? = hit
        while let v = view {
            if let menu = v.menu(for: event) {
                func titles(_ m: NSMenu) -> [String] {
                    m.items.map { $0.isSeparatorItem ? "-" : $0.submenu.map { "\($0.title)[\(titles($0).joined(separator: ","))]" } ?? $0.title }
                }
                return .success(message: titles(menu).joined(separator: "|"))
            }
            view = v.superview
        }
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
