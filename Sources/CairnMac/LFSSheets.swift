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
        SheetShell(
            title: "Track with Git LFS",
            subtitle: "Store large files matching this pattern in Git LFS",
            symbol: "externaldrive.fill.badge.plus",
            gridArea: "lfsTrackSheet",
            onCancel: { if !isRunning { onDismiss() } }
        ) {
            SheetSection("Pattern") {
                SheetRow("Pattern") {
                    TextField("Pattern", text: $pattern, prompt: Text("*.psd"))
                        .labelsHidden()
                        .font(.scaled(.body, design: .monospaced))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: Zoom.pt(248))
                        .disabled(isRunning)
                }

                SheetRowDivider()

                SheetToggleRow(
                    "Match literal filename (--filename)",
                    isOn: $isFilenameMode,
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
            Button("Track") {
                Task { await submit() }
            }
            .zoomedButtonStyle(.glassProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(trimmedPattern.isEmpty || isRunning)
        }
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
        SheetShell(
            title: "Git LFS Locks",
            subtitle: "\(locks.count) active lock\(locks.count == 1 ? "" : "s") on \(selectedRemote.isEmpty ? "remote" : selectedRemote)",
            symbol: "lock.fill",
            width: Layout.wideSheetWidth,
            gridArea: "lfsLocksSheet",
            onCancel: onDismiss
        ) {
            HStack(spacing: Space.sm) {
                if !model.remotes.isEmpty {
                    Picker("Remote", selection: $selectedRemote) {
                        ForEach(model.remotes) { remote in
                            Text(remote.name).tag(remote.name)
                        }
                    }
                    .zoomedPopup()
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                    .onChange(of: selectedRemote) { _, _ in
                        Task { await loadLocks() }
                    }
                }
                Button {
                    Task { await loadLocks() }
                } label: {
                    Label("Reload LFS locks", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.quietIcon)
                .help("Reload LFS locks")
            }
        } content: {
            if isLoading {
                ProgressView("Loading locks…")
                    .frame(maxWidth: .infinity, minHeight: Zoom.pt(220))
            } else if locks.isEmpty {
                ContentUnavailableView(
                    "No LFS Locks",
                    systemImage: "lock.open",
                    description: Text("Locked LFS files on the selected remote appear here.")
                )
                .zoomedEmptyState()
                .frame(maxWidth: .infinity, minHeight: Zoom.pt(220))
            } else {
                SheetSection {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(locks.enumerated()), id: \.element.id) { index, lock in
                                if index > 0 {
                                    SheetRowDivider()
                                }
                                HStack(spacing: Space.md) {
                                    Image(systemName: "lock.fill")
                                        .foregroundStyle(SemanticColor.warning)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(lock.path)
                                            .font(.scaled(.callout, design: .monospaced))
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                            .help(lock.path)
                                        if !lock.ownerName.isEmpty {
                                            Text("Locked by \(lock.ownerName) · #\(lock.id)")
                                                .font(.scaled(.caption))
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    Button("Unlock") {
                                        Task { await unlock(lock, force: false) }
                                    }
                                    .zoomedButtonStyle(.borderless)
                                    .controlSize(.small)
                                    Button("Force Unlock", role: .destructive) {
                                        Task { await unlock(lock, force: true) }
                                    }
                                    .zoomedButtonStyle(.borderless)
                                    .controlSize(.small)
                                }
                                .padding(.horizontal, Space.md)
                                .padding(.vertical, Space.sm)
                            }
                        }
                    }
                    .frame(minHeight: Zoom.pt(220), maxHeight: Zoom.pt(320))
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
