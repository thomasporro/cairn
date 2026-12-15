import GitCore
import SwiftUI

struct LFSTrackSheet: View {
    @Bindable var model: RepoModel
    let initialPattern: String
    let onDismiss: () -> Void

    @State private var pattern: String = ""
    @State private var isFilenameMode: Bool = false
    @State private var isRunning: Bool = false
    @State private var errorMessage: String?

    private var trimmedPattern: String {
        pattern.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Track with Git LFS")
                .font(.headline)

            Form {
                TextField("Pattern", text: $pattern, prompt: Text("*.psd"))
                    .font(.system(.body, design: .monospaced))
                Toggle("Match literal filename (--filename)", isOn: $isFilenameMode)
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
                Button("Track") {
                    Task { await submit() }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(trimmedPattern.isEmpty || isRunning)
            }
        }
        .padding(Space.margin)
        .frame(width: Layout.sheetWidth)
        .noInitialFocus()
        .onAppear { pattern = initialPattern }
    }

    private func submit() async {
        guard let url = model.url, !trimmedPattern.isEmpty else { return }
        isRunning = true
        errorMessage = nil
        defer { isRunning = false }
        do {
            try await model.withWatcherSuspended {
                try await LFSCommand.track(pattern: trimmedPattern, isFilenameMode: isFilenameMode, in: url)
            }
            await model.reload()
            onDismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct LFSLocksSheet: View {
    @Bindable var model: RepoModel
    let previewLocks: [LFSLock]?
    let onDismiss: () -> Void

    @State private var selectedRemote: String = ""
    @State private var locks: [LFSLock] = []
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack(spacing: Space.sm) {
                Text("Git LFS Locks")
                    .font(.headline)
                Text("\(locks.count)")
                    .font(.caption.monospacedDigit())
                    .padding(.horizontal, Space.sm)
                    .padding(.vertical, 2)
                    .background(Surface.countFill, in: Capsule())
                Spacer()
                if !model.remotes.isEmpty {
                    Picker("Remote", selection: $selectedRemote) {
                        ForEach(model.remotes) { remote in
                            Text(remote.name).tag(remote.name)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 140)
                    .onChange(of: selectedRemote) { _, _ in
                        Task { await loadLocks() }
                    }
                }
                Button {
                    Task { await loadLocks() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Reload LFS locks")
                .accessibilityLabel("Reload LFS locks")
            }
            .gridProbe("lfsLocksHeader", area: "lfsLocksSheet")

            Group {
                if isLoading {
                    ProgressView("Loading locks…")
                        .frame(maxWidth: .infinity, minHeight: 220)
                } else if locks.isEmpty {
                    ContentUnavailableView(
                        "No LFS Locks",
                        systemImage: "lock.open",
                        description: Text("Locked LFS files on the selected remote appear here.")
                    )
                    .frame(maxWidth: .infinity, minHeight: 220)
                } else {
                    List(locks) { lock in
                        HStack(spacing: Space.md) {
                            Image(systemName: "lock.fill")
                                .foregroundStyle(SemanticColor.warning)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(lock.path)
                                    .font(.system(.callout, design: .monospaced))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .help(lock.path)
                                if !lock.ownerName.isEmpty {
                                    Text("Locked by \(lock.ownerName) · #\(lock.id)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Button("Unlock") {
                                Task { await unlock(lock, force: false) }
                            }
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                            Button("Force Unlock", role: .destructive) {
                                Task { await unlock(lock, force: true) }
                            }
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                        }
                        .padding(.vertical, Space.xs)
                    }
                    .listStyle(.inset)
                    .frame(minHeight: 220, maxHeight: 320)
                    .overlay(RoundedRectangle(cornerRadius: Radius.xs).stroke(Surface.hairline, lineWidth: 1))
                }
            }
            .gridProbe("lfsLocksList", area: "lfsLocksSheet")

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
                Button("Done") { onDismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.cancelAction)
            }
            .gridProbe("lfsLocksActions", area: "lfsLocksSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.wideSheetWidth)
        .noInitialFocus()
        .gridArea("lfsLocksSheet", inset: Space.margin)
        .task {
            selectedRemote = model.remotes.first?.name ?? "origin"
            if let previewLocks {
                locks = previewLocks
            } else {
                await loadLocks()
            }
        }
    }

    private func loadLocks() async {
        guard previewLocks == nil, let url = model.url, !selectedRemote.isEmpty else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            locks = try await LFSCommand.locks(remote: selectedRemote, in: url)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func unlock(_ lock: LFSLock, force: Bool) async {
        guard let url = model.url, !selectedRemote.isEmpty else { return }
        if previewLocks != nil {
            locks.removeAll { $0.id == lock.id }
            return
        }
        errorMessage = nil
        do {
            try await LFSCommand.unlock(remote: selectedRemote, path: lock.path, force: force, in: url)
            locks.removeAll { $0.id == lock.id }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
