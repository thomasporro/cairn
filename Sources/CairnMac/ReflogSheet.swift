import AppKit
import GitCore
import SwiftUI

/// Reflog browser and recovery sheet: search/filter `HEAD` reflog entries, inspect a commit,
/// and recover via detached checkout or creating a branch at that revision.
struct ReflogSheet: View {
    @Bindable var model: RepoModel
    let onDismiss: () -> Void

    @State private var entries: [ReflogEntry] = []
    @State private var isLoading = true
    @State private var filterText = ""
    @State private var selectedID: String?
    @State private var fullCommitMessage = ""
    @State private var isRecovering = false
    @State private var errorMessage: String?

    private var filteredEntries: [ReflogEntry] {
        ReflogCommand.filter(entries, query: filterText)
    }

    private var selectedEntry: ReflogEntry? {
        guard let selectedID else { return nil }
        return filteredEntries.first { $0.id == selectedID }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            header
                .gridProbe("reflogHeader", area: "reflogSheet")

            searchBar
                .gridProbe("reflogSearch", area: "reflogSheet")

            listSection
                .gridProbe("reflogList", area: "reflogSheet")

            detailSection
                .gridProbe("reflogDetail", area: "reflogSheet")

            if let errorMessage {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SemanticColor.error)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(SemanticColor.error)
                        .textSelection(.enabled)
                }
                .gridProbe("reflogError", area: "reflogSheet")
            }

            footer
                .gridProbe("reflogFooter", area: "reflogSheet")
        }
        .padding(Space.margin)
        .frame(width: Layout.wideSheetWidth)
        .gridArea("reflogSheet", inset: Space.margin)
        .noInitialFocus()
        .task { await loadReflog() }
        .task(id: selectedEntry?.sha) { await loadSelectedMessage() }
    }

    private var header: some View {
        HStack(spacing: Space.sm) {
            Text("Reflog")
                .font(.headline)
            if !entries.isEmpty {
                Text("\(filteredEntries.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Space.xs)
                    .padding(.vertical, 2)
                    .background(Surface.countFill, in: Capsule())
            }
            Spacer()
            Button {
                Task { await loadReflog() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .disabled(isLoading)
            .help("Reload reflog entries")
            .accessibilityLabel("Reload reflog entries")
        }
    }

    private var searchBar: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Filter by selector, SHA, action, or message…", text: $filterText)
                .textFieldStyle(.plain)
            if !filterText.isEmpty {
                Button {
                    filterText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear reflog filter")
                .accessibilityLabel("Clear reflog filter")
            }
        }
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.xs)
        .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.xs))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.xs)
                .stroke(Surface.hairline, lineWidth: 1)
        )
    }

    @ViewBuilder
    private var listSection: some View {
        Group {
            if isLoading {
                ProgressView("Loading Reflog…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredEntries.isEmpty {
                ContentUnavailableView(
                    entries.isEmpty ? "No Reflog Entries" : "No Matching Entries",
                    systemImage: entries.isEmpty ? "clock.arrow.circlepath" : "magnifyingglass",
                    description: Text(entries.isEmpty
                        ? "This repository has no recorded HEAD movements yet."
                        : "Try a different selector, SHA, or keyword.")
                )
            } else {
                List(filteredEntries, selection: $selectedID) { entry in
                    rowView(entry)
                        .tag(entry.id)
                }
                .listStyle(.inset)
            }
        }
        .frame(height: Layout.commitDiffMinHeight)
        .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.xs))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.xs)
                .stroke(Surface.hairline, lineWidth: 1)
        )
    }

    private func rowView(_ entry: ReflogEntry) -> some View {
        HStack(spacing: Space.sm) {
            Text(entry.selector)
                .font(.caption.monospaced())
                .foregroundStyle(Palette.accentText)
                .padding(.horizontal, Space.xs)
                .padding(.vertical, 2)
                .background(Surface.refFill, in: RoundedRectangle(cornerRadius: Radius.badge))

            Text(entry.action)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, Space.xs)
                .padding(.vertical, 2)
                .background(Surface.countFill, in: RoundedRectangle(cornerRadius: Radius.badge))
                .lineLimit(1)

            Text(entry.message)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(entry.message)

            Spacer(minLength: Space.sm)

            Text(entry.shortSHA)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)

            Text(entry.authorDate, style: .relative)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: Layout.commandLogTimeWidth, alignment: .trailing)
        }
    }

    private var detailSection: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            if let entry = selectedEntry {
                HStack(spacing: Space.sm) {
                    Text(entry.selector)
                        .font(.callout.monospaced().weight(.semibold))
                    Text(entry.sha)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .help(entry.sha)
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(entry.sha, forType: .string)
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .help("Copy full commit SHA")
                    .accessibilityLabel("Copy full commit SHA")
                }

                HStack(spacing: Space.md) {
                    Label(entry.authorName, systemImage: "person")
                    Label(entry.authorDate.formatted(date: .abbreviated, time: .shortened), systemImage: "calendar")
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                Text(fullCommitMessage.isEmpty ? entry.commitSubject : fullCommitMessage)
                    .font(.callout)
                    .lineLimit(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("Select a reflog entry to inspect its commit and recover it.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(Space.md)
        .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.xs))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.xs)
                .stroke(Surface.hairline, lineWidth: 1)
        )
    }

    private var footer: some View {
        HStack(spacing: Space.sm) {
            Button("Checkout (Detached)") {
                performDetachedCheckout()
            }
            .disabled(selectedEntry == nil || isRecovering)

            Button("Create Branch Here…") {
                openCreateBranch()
            }
            .buttonStyle(.glassProminent)
            .disabled(selectedEntry == nil || isRecovering)

            Spacer()

            Button("Done") {
                onDismiss()
            }
            .keyboardShortcut(.cancelAction)
        }
    }

    private func loadReflog() async {
        guard let url = model.url else {
            entries = []
            isLoading = false
            return
        }
        isLoading = true
        errorMessage = nil
        do {
            let loaded = try await ReflogCommand.load(in: url)
            entries = loaded
            if selectedID == nil || !loaded.contains(where: { $0.id == selectedID }) {
                selectedID = loaded.first?.id
            }
            isLoading = false
        } catch {
            isLoading = false
            errorMessage = "Unable to load reflog: \(error)"
        }
    }

    private func loadSelectedMessage() async {
        guard let url = model.url, let entry = selectedEntry else {
            fullCommitMessage = ""
            return
        }
        fullCommitMessage = entry.commitSubject
        if let msg = try? await Git.run(CommitDetailCommand.fullMessageArgs(for: entry.sha), in: url),
           !Task.isCancelled,
           !msg.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            fullCommitMessage = msg.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private func performDetachedCheckout() {
        guard let url = model.url, let entry = selectedEntry, !isRecovering else { return }
        isRecovering = true
        errorMessage = nil
        Task {
            guard await model.confirmLeavingCommits(for: entry.sha) else {
                isRecovering = false
                return
            }
            do {
                try await model.withSubmodulesFollowing {
                    try await CheckoutCommand.checkoutDetached(entry.sha, in: url)
                }
                await model.reload()
                isRecovering = false
                onDismiss()
            } catch {
                isRecovering = false
                errorMessage = "\(error)"
            }
        }
    }

    private func openCreateBranch() {
        guard let entry = selectedEntry else { return }
        model.activeSheet = .createBranch(.revision(
            label: "\(entry.shortSHA) (\(entry.selector))",
            sha: entry.sha
        ))
    }
}
