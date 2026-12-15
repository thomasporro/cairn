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
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Add to .gitignore")
                .font(.headline)
                .gridProbe("ignoreTitle", area: "addToIgnoreSheet")

            Form {
                Picker("Ignore File", selection: $selectedTargetID) {
                    ForEach(targets) { target in
                        Text(target.displayName).tag(target.id)
                    }
                }
                .onChange(of: selectedTargetID) { _, newID in
                    if let target = targets.first(where: { $0.id == newID }) {
                        pattern = target.pattern
                    }
                }

                TextField("Pattern", text: $pattern)
                    .font(.system(.body, design: .monospaced))

                if selectedTarget?.isLocalOnly == true {
                    Text("Stored in .git/info/exclude for this clone only; not committed.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .fitsContent()
            .gridProbe("ignoreForm", area: "addToIgnoreSheet")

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
                Spacer()
                Button("Cancel") { onDismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Add") {
                    Task { await submit() }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(trimmedPattern.isEmpty || selectedTarget == nil)
            }
            .gridProbe("ignoreActions", area: "addToIgnoreSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .noInitialFocus()
        .gridArea("addToIgnoreSheet", inset: Space.margin)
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
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack {
                Text("Assume-Unchanged Files")
                    .font(.headline)
                Spacer()
                Text("\(files.count)")
                    .font(.caption.monospacedDigit())
                    .padding(.horizontal, Space.sm)
                    .padding(.vertical, 2)
                    .background(Surface.countFill, in: Capsule())
            }

            if isLoading {
                ProgressView("Loading…")
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else if files.isEmpty {
                ContentUnavailableView(
                    "No Assume-Unchanged Files",
                    systemImage: "eye.slash",
                    description: Text("Mark a tracked file as Assume Unchanged from its context menu in Local Changes.")
                )
                .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                List(files, id: \.self) { path in
                    HStack(spacing: Space.sm) {
                        Text(path)
                            .font(.system(.callout, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(path)
                        Spacer()
                        Button("Track Again") {
                            Task { await remove(path) }
                        }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                    }
                }
                .listStyle(.inset)
                .frame(minHeight: 160, maxHeight: 280)
                .overlay(RoundedRectangle(cornerRadius: Radius.xs).stroke(Surface.hairline, lineWidth: 1))
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(SemanticColor.error)
            }

            HStack {
                Spacer()
                Button("Done") { onDismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .noInitialFocus()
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
