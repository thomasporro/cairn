import GitCore
import SwiftUI

struct CommitSearchBar: View {
    @Bindable var model: RepoModel
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.sm) {
                Picker("Search By", selection: $model.searchMode) {
                    ForEach(CommitSearchMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .labelsHidden()
                .frame(width: 108)
                .onChange(of: model.searchMode) { _, _ in
                    Task { await model.runCommitSearch() }
                }

                TextField("Search commits…", text: $model.searchQuery)
                    .textFieldStyle(.roundedBorder)
                    .focused($fieldFocused)
                    .onSubmit {
                        Task { await model.runCommitSearch() }
                    }

                Toggle("Current branch", isOn: $model.searchOnlyCurrentBranch)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .onChange(of: model.searchOnlyCurrentBranch) { _, _ in
                        Task { await model.runCommitSearch() }
                    }

                if model.isSearchingCommitResults {
                    ProgressView()
                        .controlSize(.small)
                }

                Button {
                    model.closeCommitSearch()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .help("Close search (Esc)")
                .accessibilityLabel("Close search")
            }
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.sm)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }

            if model.hasRunCommitSearch {
                if model.searchResults.isEmpty && !model.isSearchingCommitResults {
                    HStack {
                        Text("No matching commits")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, Space.md)
                    .padding(.vertical, Space.sm)
                    .background(Surface.editor)
                    .overlay(alignment: .bottom) { Divider() }
                } else if !model.searchResults.isEmpty {
                    ScrollView(.vertical) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(model.searchResults) { commit in
                                Button {
                                    model.selectCommit(sha: commit.sha)
                                } label: {
                                    HStack(spacing: Space.sm) {
                                        Text(commit.shortSHA)
                                            .font(.system(.caption, design: .monospaced))
                                            .foregroundStyle(Palette.accentText)
                                        Text(commit.subject)
                                            .font(.callout)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                        Spacer()
                                        Text(commit.author)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, Space.md)
                                    .padding(.vertical, Space.xs)
                                    .background(model.selectedCommit == commit.id ? Surface.refFill : .clear)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .fitsContent(max: 160)
                    .background(Surface.editor)
                    .overlay(alignment: .bottom) { Divider() }
                }
            }
        }
        .onAppear {
            fieldFocused = true
        }
        .onChange(of: model.focusSearchToken) { _, _ in
            fieldFocused = true
        }
        .onExitCommand {
            model.closeCommitSearch()
        }
    }
}
