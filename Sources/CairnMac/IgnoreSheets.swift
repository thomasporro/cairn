import GitCore
import SwiftUI

struct AddToIgnoreSheet: View {
    @Bindable var model: RepoModel
    let initialPattern: String
    let onDismiss: () -> Void

    @State private var targets: [GitIgnoreTarget] = []
    @State private var selectedTargetID: String = ""
    @State private var pattern: String = ""
    @State private var errorMessage: String?

    private var selectedTarget: GitIgnoreTarget? {
        targets.first { $0.id == selectedTargetID } ?? targets.first
    }

    private var trimmedPattern: String {
        pattern.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        SheetShell(
            title: "Add to .gitignore",
            subtitle: "Exclude matching files from Git tracking",
            symbol: "eye.slash.fill",
            gridArea: "addToIgnoreSheet",
            onCancel: onDismiss
        ) {
            SheetSection("Rule") {
                SheetRow("Ignore File", caption: selectedTarget?.isLocalOnly == true ? "Stored in .git/info/exclude for this clone only." : nil) {
                    Picker("Ignore File", selection: $selectedTargetID) {
                        ForEach(targets) { target in
                            Text(target.displayName).tag(target.id)
                        }
                    }
                    .zoomedPopup()
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                    .onChange(of: selectedTargetID) { _, newID in
                        if let target = targets.first(where: { $0.id == newID }) {
                            pattern = target.pattern
                        }
                    }
                }

                SheetRowDivider()

                SheetRow("Pattern") {
                    TextField("Pattern", text: $pattern)
                        .labelsHidden()
                        .font(.scaled(.body, design: .monospaced))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: Zoom.pt(248))
                }
            }

            if let errorMessage {
                SheetBanner(kind: .error, message: errorMessage)
            }
        } footer: {
            Spacer()
            Button("Cancel", role: .cancel) { onDismiss() }
                .buttonStyle(.secondaryGlass)
                .keyboardShortcut(.cancelAction)

            Button("Add") {
                Task { await submit() }
            }
            .zoomedButtonStyle(.glassProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(trimmedPattern.isEmpty || selectedTarget == nil)
        }
        .onAppear {
            if let repo = model.url {
                targets = GitIgnoreHelper.supportedTargets(repo: repo, pattern: initialPattern)
                if let first = targets.first {
                    selectedTargetID = first.id
                    pattern = first.pattern
                }
            } else {
                pattern = initialPattern
            }
        }
    }

    private func submit() async {
        guard let target = selectedTarget, !trimmedPattern.isEmpty else { return }
        do {
            try await model.withWatcherSuspended {
                try GitIgnoreHelper.append(pattern: trimmedPattern, to: target.fullPath)
            }
            await model.loadLocalChanges()
            onDismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct AssumeUnchangedSheet: View {
    @Bindable var model: RepoModel
    let onDismiss: () -> Void

    @State private var files: [String] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        SheetShell(
            title: "Assume-Unchanged Files",
            subtitle: "Tracked files temporarily ignored by Git status",
            symbol: "eye.slash.circle.fill",
            gridArea: "assumeUnchangedSheet",
            onCancel: onDismiss
        ) {
            Text("\(files.count)")
                .font(.scaled(.caption).monospacedDigit().weight(.medium))
                .padding(.horizontal, Space.sm)
                .padding(.vertical, 2)
                .background(Surface.countFill, in: Capsule())
        } content: {
            if isLoading {
                ProgressView("Loading…")
                    .frame(maxWidth: .infinity, minHeight: Zoom.pt(160))
            } else if files.isEmpty {
                ContentUnavailableView(
                    "No Assume-Unchanged Files",
                    systemImage: "eye.slash",
                    description: Text("Mark a tracked file as Assume Unchanged from its context menu in Local Changes.")
                )
                .zoomedEmptyState()
                .frame(maxWidth: .infinity, minHeight: Zoom.pt(160))
            } else {
                SheetSection {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(files.enumerated()), id: \.element) { index, path in
                                if index > 0 {
                                    SheetRowDivider()
                                }
                                HStack(spacing: Space.sm) {
                                    Text(path)
                                        .font(.scaled(.callout, design: .monospaced))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                        .help(path)
                                    Spacer()
                                    Button("Track Again") {
                                        Task { await remove(path) }
                                    }
                                    .zoomedButtonStyle(.borderless)
                                    .controlSize(.small)
                                }
                                .padding(.horizontal, Space.md)
                                .padding(.vertical, Space.sm)
                            }
                        }
                    }
                    .frame(minHeight: Zoom.pt(160), maxHeight: Zoom.pt(280))
                }
            }

            if let errorMessage {
                SheetBanner(kind: .error, message: errorMessage)
            }
        } footer: {
            Spacer()
            Button("Done") { onDismiss() }
                .zoomedButtonStyle(.glassProminent)
                .keyboardShortcut(.cancelAction)
        }
        .task { await load() }
    }

    private func load() async {
        guard let url = model.url else {
            isLoading = false
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            files = try await AssumeUnchangedCommand.list(in: url)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func remove(_ path: String) async {
        guard let url = model.url else { return }
        do {
            try await model.withWatcherSuspended {
                try await AssumeUnchangedCommand.setAssumeUnchanged(path, enabled: false, in: url)
            }
            files.removeAll { $0 == path }
            await model.loadLocalChanges()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
