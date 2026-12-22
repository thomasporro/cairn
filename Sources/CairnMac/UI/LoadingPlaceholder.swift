import SwiftUI

/// Fills a pane whose first load is still running. Blank at first, so that a quick load does not flash a spinner.
struct LoadingPlaceholder: View {
    private let title: LocalizedStringKey
    @State private var isShown = false

    init(_ title: LocalizedStringKey) {
        self.title = title
    }

    var body: some View {
        ZStack {
            if isShown { ProgressView(title) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { isShown = true }
        }
    }
}
