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
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Initialize Git Flow")
                .font(.headline)
                .gridProbe("gitflowTitle", area: "gitFlowSheet")

            Form {
                TextField("Production Branch", text: $production)
                TextField("Development Branch", text: $develop)
                TextField("Feature Prefix", text: $feature)
                TextField("Release Prefix", text: $release)
                TextField("Hotfix Prefix", text: $hotfix)
                TextField("Version Tag Prefix", text: $versionTag, prompt: Text("Optional (e.g. v)"))
            }
            .formStyle(.grouped)
            .fitsContent()
            .gridProbe("gitflowForm", area: "gitFlowSheet")

            if let errorMessage {
                HStack(spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(errorMessage)
                        .font(.caption)
                        .textSelection(.enabled)
                }
                .padding(Space.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Surface.errorFill, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
            }

            HStack {
                if isRunning { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { onDismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isRunning)
                Button("Initialize") {
                    Task { await submit() }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSubmit)
            }
            .gridProbe("gitflowActions", area: "gitFlowSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .noInitialFocus()
        .gridArea("gitFlowSheet", inset: Space.margin)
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
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Start \(type.title)")
                .font(.headline)

            Form {
                LabeledContent("Prefix") {
                    Text(prefix)
                        .font(.system(.callout, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                TextField("Name", text: $name, prompt: Text(type == .feature ? "new-feature" : "1.0.0"))
            }
            .formStyle(.grouped)
            .fitsContent()

            if let errorMessage {
                HStack(spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(errorMessage)
                        .font(.caption)
                        .textSelection(.enabled)
                }
                .padding(Space.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Surface.errorFill, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
            }

            HStack {
                if isRunning { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { onDismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isRunning)
                Button("Start") {
                    Task { await submit() }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(trimmedName.isEmpty || isRunning)
            }
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .noInitialFocus()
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
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Finish \(type.title)")
                .font(.headline)

            Form {
                LabeledContent("Branch") {
                    Text(branch.name)
                        .font(.system(.callout, design: .monospaced))
                }
                if type == .feature {
                    Toggle("Rebase before merging (--rebase)", isOn: $rebaseBeforeMerging)
                }
                Toggle("Squash commits (--squash)", isOn: $squash)
                Toggle("Keep branch after finishing (--keep)", isOn: $keepBranch)
            }
            .formStyle(.grouped)
            .fitsContent()

            if let errorMessage {
                HStack(spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(errorMessage)
                        .font(.caption)
                        .textSelection(.enabled)
                }
                .padding(Space.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Surface.errorFill, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
            }

            HStack {
                if isRunning { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { onDismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isRunning)
                Button("Finish") {
                    Task { await submit() }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(isRunning)
            }
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .noInitialFocus()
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
