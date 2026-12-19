import GitCore
import SwiftUI

/// ⌘T and + over an open repository: the welcome list in a sheet; the pick opens in a new tab.
/// Not in C#, where a new tab shows the Welcome page.
struct NewTabSheet: View {
    var launcher: LauncherModel
    @Environment(\.dismiss) private var dismiss
    /// A welcome page model of its own, so the list is read fresh from disk.
    @State private var welcome = RepoModel()
    @State private var focusToken = 0

    var body: some View {
        SheetShell(
            title: "New Tab",
            subtitle: "Click a repository to open it in a new tab",
            symbol: "plus.square.on.square",
            width: Layout.wideSheetWidth,
            gridArea: "newTabSheet",
            onCancel: { dismiss() }
        ) {
            WelcomeView(
                model: welcome,
                focusFilterToken: focusToken,
                onOpenRepository: open,
                onPickRepository: { after { launcher.requestOpenRepository() } },
                onClone: { after { launcher.sheet = .clone() } },
                onCancel: { dismiss() }
            )
        } footer: {
            Button("Clone Repository…") { after { launcher.sheet = .clone() } }
                .buttonStyle(.secondaryGlass)
            Button("Open Repository…") { after { launcher.requestOpenRepository() } }
                .buttonStyle(.secondaryGlass)
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }
                .buttonStyle(.secondaryGlass)
                .keyboardShortcut(.cancelAction)
        }
        .onAppear { focusToken += 1 }
    }

    private func open(_ entry: RepositoryEntry) {
        dismiss()
        launcher.open(entry.url)
    }

    /// Runs `action` once this sheet is gone, so the next sheet or the folder picker can present.
    private func after(_ action: @escaping @MainActor () -> Void) {
        launcher.pendingPaletteAction = action
        dismiss()
    }
}
