import GitCore
import SwiftUI

struct GitFlowInitSheet: View {
    @Bindable var model: RepoModel
    let onDismiss: () -> Void

    @State private var production: String = "main"
    @State private var develop: String = "develop"
    @State private var feature: String = "feature/"
    @State private var release: String = "release/"
    @State private var hotfix: String = "hotfix/"
    @State private var versionTag: String = ""
    @State private var isRunning: Bool = false
    @State private var errorMessage: String?

    private var canSubmit: Bool {
        !production.trimmingCharacters(in: .whitespaces).isEmpty
            && !develop.trimmingCharacters(in: .whitespaces).isEmpty
            && !feature.trimmingCharacters(in: .whitespaces).isEmpty
            && !release.trimmingCharacters(in: .whitespaces).isEmpty
            && !hotfix.trimmingCharacters(in: .whitespaces).isEmpty
            && !isRunning
    }

    var body: some View {
        SheetShell(
            title: "Initialize Git Flow",
            subtitle: "Configure branch names and prefixes for Git Flow",
            symbol: "point.3.connected.trianglepath.dotted",
            gridArea: "gitFlowSheet",
            onCancel: { if !isRunning { onDismiss() } }
        ) {
            SheetSection("Branches") {
                SheetRow("Production Branch") {
                    TextField("Production Branch", text: $production)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: Zoom.pt(224))
                        .disabled(isRunning)
                }

                SheetRowDivider()

                SheetRow("Development Branch") {
                    TextField("Development Branch", text: $develop)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: Zoom.pt(224))
                        .disabled(isRunning)
                }
            }

            SheetSection("Prefixes") {
                SheetRow("Feature Prefix") {
                    TextField("Feature Prefix", text: $feature)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: Zoom.pt(224))
                        .disabled(isRunning)
                }

                SheetRowDivider()

                SheetRow("Release Prefix") {
                    TextField("Release Prefix", text: $release)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: Zoom.pt(224))
                        .disabled(isRunning)
                }

                SheetRowDivider()

                SheetRow("Hotfix Prefix") {
                    TextField("Hotfix Prefix", text: $hotfix)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: Zoom.pt(224))
                        .disabled(isRunning)
                }

                SheetRowDivider()

                SheetRow("Version Tag Prefix") {
                    TextField("Version Tag Prefix", text: $versionTag, prompt: Text("Optional (e.g. v)"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: Zoom.pt(224))
                        .disabled(isRunning)
                }
            }

            if let errorMessage {
                SheetBanner(kind: .error, message: errorMessage)
            }
        } footer: {
            if isRunning { ProgressView().controlSize(Zoom.controlSize(.small)) }
            Spacer()
            Button("Cancel", role: .cancel) { onDismiss() }
                .buttonStyle(.secondaryGlass)
                .keyboardShortcut(.cancelAction)
                .disabled(isRunning)
            Button("Initialize") {
                Task { await submit() }
            }
            .zoomedButtonStyle(.glassProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(!canSubmit)
        }
        .onAppear {
            if let current = model.currentBranch?.name, !current.isEmpty {
                production = current
            }
        }
    }

    private func submit() async {
        guard let url = model.url else { return }
        isRunning = true
        errorMessage = nil
        defer { isRunning = false }
        do {
            try await model.withWatcherSuspended {
                try await GitFlowCommand.initialize(
                    production: production.trimmingCharacters(in: .whitespaces),
                    develop: develop.trimmingCharacters(in: .whitespaces),
                    feature: feature.trimmingCharacters(in: .whitespaces),
                    release: release.trimmingCharacters(in: .whitespaces),
                    hotfix: hotfix.trimmingCharacters(in: .whitespaces),
                    tag: versionTag.trimmingCharacters(in: .whitespaces),
                    in: url
                )
            }
            await model.reload()
            onDismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct GitFlowStartSheet: View {
    @Bindable var model: RepoModel
    let type: GitFlowBranchType
    let onDismiss: () -> Void

    @State private var name: String = ""
    @State private var isRunning: Bool = false
    @State private var errorMessage: String?

    private var prefix: String {
        model.gitFlow.prefix(for: type)
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        SheetShell(
            title: "Start \(type.title)",
            subtitle: "Create and switch to a new Git Flow \(type.title.lowercased()) branch",
            symbol: "play.circle.fill",
            gridArea: "gitFlowStartSheet",
            onCancel: { if !isRunning { onDismiss() } }
        ) {
            SheetSection("Branch") {
                SheetRow("Prefix") {
                    Text(prefix)
                        .font(.scaled(.callout, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                SheetRowDivider()

                SheetRow("Name") {
                    TextField("Name", text: $name, prompt: Text(type == .feature ? "new-feature" : "1.0.0"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: Zoom.pt(240))
                        .disabled(isRunning)
                }
            }

            if let errorMessage {
                SheetBanner(kind: .error, message: errorMessage)
            }
        } footer: {
            if isRunning { ProgressView().controlSize(Zoom.controlSize(.small)) }
            Spacer()
            Button("Cancel", role: .cancel) { onDismiss() }
                .buttonStyle(.secondaryGlass)
                .keyboardShortcut(.cancelAction)
                .disabled(isRunning)
            Button("Start") {
                Task { await submit() }
            }
            .zoomedButtonStyle(.glassProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(trimmedName.isEmpty || isRunning)
        }
    }

    private func submit() async {
        guard let url = model.url, !trimmedName.isEmpty else { return }
        isRunning = true
        errorMessage = nil
        defer { isRunning = false }
        do {
            try await model.withWatcherSuspended {
                try await GitFlowCommand.start(type: type, name: trimmedName, in: url)
            }
            await model.reload()
            onDismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct GitFlowFinishSheet: View {
    @Bindable var model: RepoModel
    let branch: Branch
    let type: GitFlowBranchType
    let onDismiss: () -> Void

    @State private var rebaseBeforeMerging: Bool = false
    @State private var squash: Bool = false
    @State private var keepBranch: Bool = false
    @State private var isRunning: Bool = false
    @State private var errorMessage: String?

    var body: some View {
        SheetShell(
            title: "Finish \(type.title)",
            subtitle: "Merge and clean up this Git Flow branch",
            symbol: "checkmark.circle.fill",
            gridArea: "gitFlowFinishSheet",
            onCancel: { if !isRunning { onDismiss() } }
        ) {
            SheetSection("Branch") {
                SheetRow("Target") {
                    RefBadgeView(name: branch.name, kind: branch.isCurrent ? .head : .localBranch)
                }
            }

            SheetSection("Options") {
                if type == .feature {
                    SheetToggleRow(
                        "Rebase before merging (--rebase)",
                        isOn: $rebaseBeforeMerging,
                        disabled: isRunning
                    )
                    SheetRowDivider()
                }

                SheetToggleRow(
                    "Squash commits (--squash)",
                    isOn: $squash,
                    disabled: isRunning
                )

                SheetRowDivider()

                SheetToggleRow(
                    "Keep branch after finishing (--keep)",
                    isOn: $keepBranch,
                    disabled: isRunning
                )
            }

            if let errorMessage {
                SheetBanner(kind: .error, message: errorMessage)
            }
        } footer: {
            if isRunning { ProgressView().controlSize(Zoom.controlSize(.small)) }
            Spacer()
            Button("Cancel", role: .cancel) { onDismiss() }
                .buttonStyle(.secondaryGlass)
                .keyboardShortcut(.cancelAction)
                .disabled(isRunning)
            Button("Finish") {
                Task { await submit() }
            }
            .zoomedButtonStyle(.glassProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(isRunning)
        }
    }

    private func submit() async {
        guard let url = model.url else { return }
        isRunning = true
        errorMessage = nil
        defer { isRunning = false }
        let short = model.gitFlow.shortName(for: branch.name, type: type)
        do {
            try await model.withWatcherSuspended {
                try await GitFlowCommand.finish(
                    type: type,
                    name: short,
                    rebase: type == .feature ? rebaseBeforeMerging : false,
                    squash: squash,
                    keepBranch: keepBranch,
                    in: url
                )
            }
            await model.reload()
            onDismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
