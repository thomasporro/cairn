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
        SheetShell(
            title: "Apply Patch",
            subtitle: "Apply changes from a .patch or .diff file to your working tree",
            symbol: "bandage.fill",
            gridArea: "applySheet",
            onCancel: { if !isRunning { onDismiss() } }
        ) {
            SheetSection("Patch") {
                SheetRow("Patch File") {
                    HStack(spacing: Space.sm) {
                        TextField("", text: $patchPath, prompt: Text("/path/to/changes.patch"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .frame(width: Zoom.pt(184))
                            .disabled(isRunning)
                        Button("Choose…") { choosePatchFile() }
                            .controlSize(.small)
                            .disabled(isRunning)
                    }
                }

                SheetRowDivider()

                SheetToggleRow(
                    "Ignore whitespace changes",
                    isOn: $ignoreWhitespace,
                    disabled: isRunning
                )

                SheetRowDivider()

                SheetRow("Whitespace") {
                    Picker("Whitespace", selection: $whitespaceMode) {
                        ForEach(ApplyWhitespaceMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .zoomedPopup()
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                    .disabled(ignoreWhitespace || isRunning)
                }
            }

            if isRunning {
                SheetProgressStrip(text: "Applying patch…")
            }

            if let errorMessage {
                SheetBanner(kind: .error, message: errorMessage)
            }
        } footer: {
            Spacer()
            Button("Cancel", role: .cancel) { onDismiss() }
                .buttonStyle(.secondaryGlass)
                .keyboardShortcut(.cancelAction)
                .disabled(isRunning)
            Button("Apply") {
                Task { await runApply() }
            }
            .zoomedButtonStyle(.glassProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(trimmedPath.isEmpty || isRunning)
        }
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
        SheetShell(
            title: "Export Archive",
            subtitle: "Create a compressed snapshot of this revision",
            symbol: "archivebox.fill",
            gridArea: "archiveSheet",
            onCancel: { if !isRunning { onDismiss() } }
        ) {
            SheetSection("Archive") {
                SheetRow("Revision") {
                    Text(label)
                        .font(.scaled(.callout, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                SheetRowDivider()

                SheetRow("Save To") {
                    HStack(spacing: Space.sm) {
                        TextField("", text: $outputPath, prompt: Text("archive.zip"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .frame(width: Zoom.pt(184))
                            .disabled(isRunning)
                        Button("Choose…") { chooseDestination() }
                            .controlSize(.small)
                            .disabled(isRunning)
                    }
                }
            }

            if isRunning {
                SheetProgressStrip(text: "Creating archive…")
            }

            if let errorMessage {
                SheetBanner(kind: .error, message: errorMessage)
            }
        } footer: {
            Spacer()
            Button("Cancel", role: .cancel) { onDismiss() }
                .buttonStyle(.secondaryGlass)
                .keyboardShortcut(.cancelAction)
                .disabled(isRunning)
            Button("Export Archive") {
                Task { await runArchive() }
            }
            .zoomedButtonStyle(.glassProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(trimmedPath.isEmpty || isRunning)
        }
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
