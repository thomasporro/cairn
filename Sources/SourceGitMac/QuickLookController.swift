import AppKit
import GitCore
import QuickLookUI

/// Lightweight AppKit controller bridging `QLPreviewPanel` for SwiftUI file lists.
@MainActor
final class QuickLookController: NSObject {
    static let shared = QuickLookController()

    private var items: [URL] = []
    private var loadTask: Task<Void, Never>?

    var isVisible: Bool {
        QLPreviewPanel.sharedPreviewPanelExists() && (QLPreviewPanel.shared()?.isVisible == true)
    }

    /// Returns true when the key window's first responder is an editable text view (`TextField` / `TextEditor`).
    static func isTextInputFocused() -> Bool {
        guard let responder = NSApp.keyWindow?.firstResponder else { return false }
        return responder is NSTextView || responder is NSText
    }

    /// Toggles Quick Look for local working-tree file URLs (used by the Space shortcut).
    func togglePreview(urls: [URL], currentIndex: Int = 0) {
        let existing = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        if isVisible {
            if existing == items || existing.isEmpty {
                close()
            } else {
                show(urls: existing, currentIndex: currentIndex)
            }
            return
        }
        guard !existing.isEmpty else { return }
        show(urls: existing, currentIndex: currentIndex)
    }

    /// Always opens or updates Quick Look for local working-tree file URLs (used by context menus).
    func preview(urls: [URL], currentIndex: Int = 0) {
        let existing = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !existing.isEmpty else { return }
        show(urls: existing, currentIndex: currentIndex)
    }

    /// Updates the open Quick Look panel if it is already visible.
    func updateIfVisible(urls: [URL], currentIndex: Int = 0) {
        guard isVisible else { return }
        let existing = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !existing.isEmpty else { return }
        show(urls: existing, currentIndex: currentIndex)
    }

    /// Toggles Quick Look for a historical git blob at `revision:path`.
    func toggleRevisionFile(revision: String, path: String, in repo: URL) {
        if isVisible {
            close()
            return
        }
        previewRevisionFile(revision: revision, path: path, in: repo)
    }

    /// Materializes `revision:path` into the temp cache and opens Quick Look.
    func previewRevisionFile(revision: String, path: String, in repo: URL) {
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            do {
                let fileURL = try await QuickLookCache.shared.materialize(revision: revision, path: path, in: repo)
                guard !Task.isCancelled else { return }
                self?.show(urls: [fileURL], currentIndex: 0)
            } catch {
                // Ignore cancellation or unreadable blobs silently.
            }
        }
    }

    /// Updates the open Quick Look panel to a newly selected revision file if visible.
    func updateRevisionFileIfVisible(revision: String, path: String, in repo: URL) {
        guard isVisible else { return }
        previewRevisionFile(revision: revision, path: path, in: repo)
    }

    func close() {
        loadTask?.cancel()
        loadTask = nil
        if QLPreviewPanel.sharedPreviewPanelExists() {
            QLPreviewPanel.shared()?.orderOut(nil)
        }
    }

    func cleanup() {
        loadTask?.cancel()
        loadTask = nil
        QuickLookCache.shared.cleanup()
    }

    private func show(urls: [URL], currentIndex: Int) {
        guard !urls.isEmpty, let panel = QLPreviewPanel.shared() else { return }
        items = urls
        panel.dataSource = self
        panel.delegate = self
        panel.currentPreviewItemIndex = min(max(0, currentIndex), urls.count - 1)
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }
}

extension QuickLookController: QLPreviewPanelDataSource {
    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated {
            items.count
        }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        let url: URL? = MainActor.assumeIsolated {
            guard items.indices.contains(index) else { return nil }
            return items[index]
        }
        return url as NSURL?
    }
}

extension QuickLookController: QLPreviewPanelDelegate {
    nonisolated func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        if event.type == .keyDown, event.charactersIgnoringModifiers == " " {
            MainActor.assumeIsolated {
                close()
            }
            return true
        }
        return false
    }
}
