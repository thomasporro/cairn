import GitCore
import SwiftUI

struct CommitSearchBar: View {
    @Bindable var model: RepoModel
    @FocusState private var fieldFocused: Bool
    @State private var highlightedIndex: Int?

    private var supportsTextOptions: Bool {
        model.searchMode == .message || model.searchMode == .author || model.searchMode == .content
    }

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
                        if let idx = highlightedIndex, model.searchResults.indices.contains(idx) {
                            model.selectCommit(sha: model.searchResults[idx].sha)
                        } else {
                            Task { await model.runCommitSearch() }
                        }
                    }
                    .onKeyPress(.downArrow) {
                        moveSelection(delta: 1)
                        return .handled
                    }
                    .onKeyPress(.upArrow) {
                        moveSelection(delta: -1)
                        return .handled
                    }

                if supportsTextOptions {
                    Toggle(isOn: $model.searchCaseSensitive) {
                        Text("Aa")
                            .font(.caption.weight(.semibold))
                    }
                    .toggleStyle(.button)
                    .controlSize(.small)
                    .help("Match case")
                    .accessibilityLabel("Case Sensitive")
                    .onChange(of: model.searchCaseSensitive) { _, _ in
                        Task { await model.runCommitSearch() }
                    }

                    Toggle(isOn: $model.searchUseRegex) {
                        Text(".*")
                            .font(.caption.monospaced().weight(.semibold))
                    }
                    .toggleStyle(.button)
                    .controlSize(.small)
                    .help("Use regular expression")
                    .accessibilityLabel("Regular Expression")
                    .onChange(of: model.searchUseRegex) { _, _ in
                        Task { await model.runCommitSearch() }
                    }
                }

                Toggle("Current branch", isOn: $model.searchOnlyCurrentBranch)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .onChange(of: model.searchOnlyCurrentBranch) { _, _ in
                        Task { await model.runCommitSearch() }
                    }

                if !model.recentCommitSearches.isEmpty {
                    Menu {
                        ForEach(model.recentCommitSearches, id: \.self) { query in
                            Button(query) {
                                model.searchQuery = query
                                Task { await model.runCommitSearch() }
                            }
                        }
                        Divider()
                        Button("Clear Recent Searches") {
                            model.recentCommitSearches = []
                        }
                    } label: {
                        Image(systemName: "clock.arrow.circlepath")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("Recent Searches")
                    .accessibilityLabel("Recent Searches")
                }

                if model.isSearchingCommitResults {
                    ProgressView()
                        .controlSize(.small)
                } else if model.hasRunCommitSearch {
                    let count = model.searchResults.count
                    Text("\(count) \(count == 1 ? "commit" : "commits")")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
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
                    ScrollViewReader { proxy in
                        ScrollView(.vertical) {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(model.searchResults.enumerated()), id: \.element.id) { index, commit in
                                    let isActive = highlightedIndex == index || model.selectedCommit == commit.id
                                    Button {
                                        highlightedIndex = index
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
                                        .background(isActive ? Surface.refFill : .clear)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .id(index)
                                }
                            }
                        }
                        .fitsContent(max: 160)
                        .background(Surface.editor)
                        .overlay(alignment: .bottom) { Divider() }
                        .onChange(of: highlightedIndex) { _, target in
                            if let target {
                                proxy.scrollTo(target, anchor: .center)
                            }
                        }
                    }
                }
            }
        }
        .onAppear {
            fieldFocused = true
        }
        .onChange(of: model.focusSearchToken) { _, _ in
            fieldFocused = true
        }
        .onChange(of: model.searchResults.map(\.id)) { _, _ in
            highlightedIndex = model.searchResults.isEmpty ? nil : 0
        }
        .onExitCommand {
            model.closeCommitSearch()
        }
    }

    private func moveSelection(delta: Int) {
        let count = model.searchResults.count
        guard count > 0 else { return }
        let next: Int
        if let current = highlightedIndex {
            next = (current + delta + count) % count
        } else {
            next = delta >= 0 ? 0 : count - 1
        }
        highlightedIndex = next
        model.selectCommit(sha: model.searchResults[next].sha)
    }
}
