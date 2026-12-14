import GitCore
import SwiftUI

struct SetUpstreamSheet: View {
    @Bindable var model: RepoModel
    let localBranch: Branch
    let onDismiss: () -> Void

    @State private var selectedRemoteRef = ""
    @State private var unsetUpstream = false
    @State private var isRunning = false
    @State private var errorMessage: String?

    private var remoteBranches: [Branch] {
        model.branches.filter(\.isRemote).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var selectedRemoteBranch: Branch? {
        remoteBranches.first(where: { $0.ref == selectedRemoteRef })
    }

    private var hasChange: Bool {
        if unsetUpstream {
            return !localBranch.upstream.isEmpty
        }
        guard let target = selectedRemoteBranch else { return false }
        return target.ref != localBranch.upstream
    }

    private var canSubmit: Bool {
        !isRunning && hasChange
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Set Upstream")
                .font(.headline)
                .gridProbe("setUpstreamTitle", area: "setUpstreamSheet")

            Form {
                LabeledContent("Local Branch") {
                    Label(localBranch.name, systemImage: "arrow.triangle.branch")
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                if remoteBranches.isEmpty {
                    LabeledContent("Upstream") {
                        Text("No remote branches available")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Picker("Upstream", selection: $selectedRemoteRef) {
                        ForEach(remoteBranches) { branch in
                            Text(branch.name).tag(branch.ref)
                        }
                    }
                    .disabled(isRunning || unsetUpstream)
                }

                Toggle("Unset upstream", isOn: $unsetUpstream)
                    .disabled(isRunning || localBranch.upstream.isEmpty)
            }
            .formStyle(.grouped)
            .fitsContent()
            .gridProbe("setUpstreamForm", area: "setUpstreamSheet")

            if let errorMessage {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(SemanticColor.error)
                }
                .gridProbe("setUpstreamError", area: "setUpstreamSheet")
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

                Button("Save") {
                    submit()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSubmit)
            }
            .gridProbe("setUpstreamActions", area: "setUpstreamSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .gridArea("setUpstreamSheet", inset: Space.margin)
        .noInitialFocus()
        .onAppear {
            if !localBranch.upstream.isEmpty,
               let existing = remoteBranches.first(where: { $0.ref == localBranch.upstream })
            {
                selectedRemoteRef = existing.ref
            } else if let matching = remoteBranches.first(where: { $0.remoteAndBranch?.branch == localBranch.name }) {
                selectedRemoteRef = matching.ref
            } else if let first = remoteBranches.first {
                selectedRemoteRef = first.ref
            }
        }
    }

    private func submit() {
        guard let url = model.url, canSubmit else { return }
        isRunning = true
        errorMessage = nil

        let branchName = localBranch.name
        let tracking: String? = unsetUpstream ? nil : selectedRemoteBranch?.name

        Task {
            do {
                try await model.withWatcherSuspended {
                    try await BranchCommand.setUpstream(branch: branchName, tracking: tracking, in: url)
                }
                await model.reload()
                isRunning = false
                onDismiss()
            } catch {
                isRunning = false
                errorMessage = "\(error)"
            }
        }
    }
}
