import AppKit
import GitCore
import SwiftUI
import UniformTypeIdentifiers

struct ApplyPatchSheet: View {
    @Bindable var model: RepoModel
    let onDismiss: () -> Void

    @State private var patchPath: String = ""
    @State private var ignoreWhitespace: Bool = false
    @State private var whitespaceMode: ApplyWhitespaceMode = .nowarn
    @State private var isRunning: Bool = false
    @State private var errorMessage: String?

    private var trimmedPath: String {
        patchPath.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Apply Patch")
                .font(.headline)
                .gridProbe("applyTitle", area: "applySheet")

            Form {
                LabeledContent("Patch File") {
                    HStack(spacing: Space.sm) {
                        TextField("", text: $patchPath, prompt: Text("/path/to/changes.patch"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                        Button("Choose…") { choosePatchFile() }
                            .controlSize(.small)
                    }
                }

                Toggle("Ignore whitespace changes", isOn: $ignoreWhitespace)

                Picker("Whitespace", selection: $whitespaceMode) {
                    ForEach(ApplyWhitespaceMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .disabled(ignoreWhitespace)
            }
            .formStyle(.grouped)
            .fitsContent()
            .gridProbe("applyForm", area: "applySheet")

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
                if isRunning {
                    ProgressView().controlSize(.small)
                    Text("Applying patch…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") { onDismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isRunning)
                Button("Apply") {
                    Task { await runApply() }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(trimmedPath.isEmpty || isRunning)
            }
            .gridProbe("applyActions", area: "applySheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .noInitialFocus()
        .gridArea("applySheet", inset: Space.margin)
    }

    private func choosePatchFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType(filenameExtension: "patch"), UTType(filenameExtension: "diff"), .plainText].compactMap { $0 }
        if panel.runModal() == .OK, let url = panel.url {
            patchPath = url.path
        }
    }

    private func runApply() async {
        guard let repo = model.url, !trimmedPath.isEmpty else { return }
        isRunning = true
        errorMessage = nil
        defer { isRunning = false }
        do {
            try await model.withWatcherSuspended {
                try await PatchArchiveCommand.applyPatch(
                    file: URL(fileURLWithPath: trimmedPath),
                    ignoreWhitespace: ignoreWhitespace,
                    whitespaceMode: whitespaceMode,
                    in: repo
                )
            }
            await model.loadLocalChanges()
            model.sidebarSelection = .localChanges
            onDismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct ArchiveSheet: View {
    @Bindable var model: RepoModel
    let revision: String
    let label: String
    let onDismiss: () -> Void

    @State private var outputPath: String = ""
    @State private var isRunning: Bool = false
    @State private var errorMessage: String?

    private var trimmedPath: String {
        outputPath.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Export Archive")
                .font(.headline)

            Form {
                LabeledContent("Revision") {
                    Text(label)
                        .font(.system(.callout, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                LabeledContent("Save To") {
                    HStack(spacing: Space.sm) {
                        TextField("", text: $outputPath, prompt: Text("archive.zip"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                        Button("Choose…") { chooseDestination() }
                            .controlSize(.small)
                    }
                }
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
                if isRunning {
                    ProgressView().controlSize(.small)
                    Text("Creating archive…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") { onDismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isRunning)
                Button("Export Archive") {
                    Task { await runArchive() }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(trimmedPath.isEmpty || isRunning)
            }
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .noInitialFocus()
        .onAppear {
            if outputPath.isEmpty, let repo = model.url {
                let sanitized = label.replacingOccurrences(of: "/", with: "-")
                outputPath = repo.deletingLastPathComponent()
                    .appendingPathComponent("\(repo.lastPathComponent)-\(sanitized).zip").path
            }
        }
    }

    private func chooseDestination() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.nameFieldStringValue = (outputPath as NSString).lastPathComponent
        if panel.runModal() == .OK, let url = panel.url {
            outputPath = url.path
        }
    }

    private func runArchive() async {
        guard let repo = model.url, !trimmedPath.isEmpty else { return }
        isRunning = true
        errorMessage = nil
        defer { isRunning = false }
        do {
            try await PatchArchiveCommand.archive(revision: revision, saveTo: URL(fileURLWithPath: trimmedPath), in: repo)
            onDismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
