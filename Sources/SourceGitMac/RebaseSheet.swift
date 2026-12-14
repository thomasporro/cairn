import GitCore
import SwiftUI

enum RebaseTarget: Identifiable, Hashable {
    case branch(Branch)
    case commit(Commit)

    var id: String {
        switch self {
        case .branch(let b): "branch:\(b.ref)"
        case .commit(let c): "commit:\(c.sha)"
        }
    }

    var revision: String {
        switch self {
        case .branch(let b): b.name
        case .commit(let c): c.sha
        }
    }

    var iconName: String {
        switch self {
        case .branch: "arrow.triangle.branch"
        case .commit: "circle.fill"
        }
    }

    var label: String {
        switch self {
        case .branch(let b): b.name
        case .commit(let c): "\(c.shortSHA) \(c.subject)"
        }
    }
}

struct RebaseSheet: View {
    @Bindable var model: RepoModel
    let target: RebaseTarget
    let onDismiss: () -> Void

    @State private var autoStash = true
    @State private var noVerify = false
    @State private var isRunning = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Rebase Current Branch")
                .font(.headline)
                .gridProbe("rebaseTitle", area: "rebaseSheet")

            Form {
                if let current = model.currentBranch {
                    LabeledContent("Branch") {
                        Label(current.name, systemImage: "arrow.triangle.branch")
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                LabeledContent("Onto") {
                    Label(target.label, systemImage: target.iconName)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(target.label)
                }

                Toggle("Auto-stash local changes", isOn: $autoStash)
                    .disabled(isRunning)
                    .help("Automatically stash and reapply uncommitted changes (--autostash)")

                Toggle("Bypass hooks", isOn: $noVerify)
                    .disabled(isRunning)
                    .help("Skip pre-rebase git hooks (--no-verify)")
            }
            .formStyle(.grouped)
            .fitsContent()
            .gridProbe("rebaseForm", area: "rebaseSheet")

            if let errorMessage {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(SemanticColor.error)
                }
                .gridProbe("rebaseError", area: "rebaseSheet")
            }

            HStack(spacing: Space.sm) {
                if isRunning {
                    ProgressView()
                        .controlSize(.small)
                }
                Spacer()
                Button("Cancel", role: .cancel) {
                    onDismiss()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(isRunning)

                Button("Rebase") {
                    submit()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(isRunning)
            }
            .gridProbe("rebaseActions", area: "rebaseSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("rebaseSheet", inset: Space.margin)
        .noInitialFocus()
    }

    private func submit() {
        guard let url = model.url, !isRunning else { return }
        isRunning = true
        errorMessage = nil

        let rev = target.revision
        let stash = autoStash
        let bypass = noVerify

        Task {
            do {
                try await model.withWatcherSuspended {
                    try await RebaseCommand.rebase(onto: rev, autoStash: stash, noVerify: bypass, in: url)
                }
                await model.reload()
                isRunning = false
                onDismiss()
            } catch {
                await model.reload()
                isRunning = false
                if InProgressCommand.detect(in: url)?.operation == .rebase {
                    model.sidebarSelection = .localChanges
                    onDismiss()
                } else {
                    errorMessage = "\(error)"
                }
            }
        }
    }
}
