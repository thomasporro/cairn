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
        SheetShell(
            title: "Set Upstream",
            subtitle: "Choose the remote branch tracked by this local branch",
            symbol: "link.circle.fill",
            gridArea: "setUpstreamSheet",
            onCancel: { if !isRunning { onDismiss() } }
        ) {
            SheetSection("Tracking") {
                SheetRow("Local Branch") {
                    RefBadgeView(name: localBranch.name, kind: localBranch.isCurrent ? .head : .localBranch)
                }

                SheetRowDivider()

                if remoteBranches.isEmpty {
                    SheetRow("Upstream") {
                        Text("No remote branches available")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    SheetRow("Upstream") {
                        Picker("Upstream", selection: $selectedRemoteRef) {
                            ForEach(remoteBranches) { branch in
                                Text(branch.name).tag(branch.ref)
                            }
                        }
                        .zoomedPopup()
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .fixedSize()
                        .disabled(isRunning || unsetUpstream)
                    }
                }

                SheetRowDivider()

                SheetToggleRow(
                    "Unset upstream",
                    isOn: $unsetUpstream,
                    disabled: isRunning || localBranch.upstream.isEmpty
                )
            }

            if let errorMessage {
                SheetBanner(kind: .error, message: errorMessage)
            }
        } footer: {
            if isRunning {
                ProgressView()
                    .controlSize(Zoom.controlSize(.small))
            }
            Spacer()
            Button("Cancel", role: .cancel) {
                onDismiss()
            }
            .buttonStyle(.secondaryGlass)
            .keyboardShortcut(.cancelAction)
            .disabled(isRunning)

            Button("Save") {
                submit()
            }
            .zoomedButtonStyle(.glassProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(!canSubmit)
        }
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
