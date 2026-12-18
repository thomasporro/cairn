import AppKit
import GitCore
import SwiftUI

/// Floating Liquid Glass find pill anchored over the History commit graph.
struct CommitSearchBar: View {
    @Bindable var model: RepoModel
    @FocusState private var fieldFocused: Bool
    @State private var suggestions: [CommitSearchSuggestion] = []
    @State private var highlighted: CommitSearchSuggestion.ID?
    /// The query whose suggestions were used or closed; typing brings them back.
    @State private var settledQuery: String?

    private var supportsTextOptions: Bool {
        model.searchMode == .message || model.searchMode == .author || model.searchMode == .content
    }

    private var placeholder: String {
        switch model.searchMode {
        case .message: "Search messages…"
        case .author: "Filter by author…"
        case .sha: "Commit SHA…"
        case .path: "File path…"
        case .content: "Search diff content…"
        }
    }

    private var shortModeTitle: String {
        switch model.searchMode {
        case .message: "Message"
        case .author: "Author"
        case .sha: "SHA"
        case .path: "Path"
        case .content: "Content"
        }
    }

    private func modeSymbol(_ mode: CommitSearchMode) -> String {
        switch mode {
        case .message: "text.quote"
        case .author: "person"
        case .sha: "number"
        case .path: "doc"
        case .content: "doc.text.magnifyingglass"
        }
    }

    private var trimmedQuery: String {
        model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var matchCounterText: String? {
        guard model.hasRunCommitSearch, model.searchError == nil else { return nil }
        let count = model.searchResults.count
        if count == 0 {
            return "0 matches"
        }
        let current = (model.searchMatchIndex ?? 0) + 1
        let totalText = count >= 1000 ? "1,000+" : "\(count)"
        return "\(current) of \(totalText)"
    }

    private var showEmptyBranchRecovery: Bool {
        model.hasRunCommitSearch
            && model.searchError == nil
            && model.searchResults.isEmpty
            && !model.isSearchingCommitResults
            && model.searchOnlyCurrentBranch
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: Space.sm) {
                modeMenu
                searchField
                textOptionToggles
                stepButtons
                optionsMenu
                closeButton
            }
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.sm)

            if !suggestions.isEmpty {
                Divider()
                CommitSearchSuggestionList(suggestions: suggestions, highlighted: highlighted, onPick: pick)
            } else if let error = model.searchError {
                Divider()
                HStack(spacing: Space.xs) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.scaled(.caption))
                        .foregroundStyle(SemanticColor.error)
                    Text(error)
                        .font(.scaled(.caption))
                        .foregroundStyle(SemanticColor.error)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Space.sm)
                .padding(.vertical, Space.xs)
            } else if showEmptyBranchRecovery {
                Divider()
                HStack(spacing: Space.sm) {
                    Text("No matches on current branch")
                        .font(.scaled(.caption))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button("Search All Branches") {
                        model.searchOnlyCurrentBranch = false
                    }
                    .zoomedButtonStyle(.borderless)
                    .controlSize(.small)
                    .foregroundStyle(Palette.accentText)
                }
                .padding(.horizontal, Space.sm)
                .padding(.vertical, Space.xs)
            } else if let match = currentMatch {
                Divider()
                mergedStatus(of: match)
            }
        }
        .frame(width: Zoom.pt(496))
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .shadow(color: Surface.tabShadow, radius: Space.sm, y: 2)
        .onAppear {
            fieldFocused = true
        }
        .onChange(of: model.focusSearchToken) { _, _ in
            fieldFocused = true
        }
        .onChange(of: model.searchQuery) { _, newValue in
            if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                model.searchResults = []
                model.searchMatchIndex = nil
                model.searchError = nil
                model.lastExecutedSearchKey = ""
                model.hasRunCommitSearch = false
            }
        }
        .task(id: model.currentSearchKey) {
            guard !trimmedQuery.isEmpty else { return }
            guard model.currentSearchKey != model.lastExecutedSearchKey else { return }
            let delayMs: UInt64 = model.searchMode == .content ? 450 : 220
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard !Task.isCancelled else { return }
            await model.runCommitSearch()
        }
        .task(id: "\(model.searchMode.rawValue)|\(model.searchQuery)") { await loadSuggestions() }
        .onExitCommand {
            if !suggestions.isEmpty {
                settle(on: model.searchQuery)
            } else if !model.searchQuery.isEmpty {
                model.searchQuery = ""
                model.searchResults = []
                model.searchMatchIndex = nil
                model.searchError = nil
                model.lastExecutedSearchKey = ""
                model.hasRunCommitSearch = false
            } else {
                model.closeCommitSearch()
            }
        }
    }

    private var currentMatch: Commit? {
        guard model.hasRunCommitSearch, model.searchError == nil else { return nil }
        let index = model.searchMatchIndex ?? 0
        return model.searchResults.indices.contains(index) ? model.searchResults[index] : nil
    }

    private func mergedStatus(of commit: Commit) -> some View {
        let branch = model.currentBranch?.name ?? "HEAD"
        return Label(
            commit.isMerged ? "Merged into \(branch)" : "Not merged into \(branch)",
            systemImage: commit.isMerged ? "checkmark.circle.fill" : "circle.dashed"
        )
        .font(.scaled(.caption))
        .foregroundStyle(commit.isMerged ? SemanticColor.added : .secondary)
        .lineLimit(1)
        .truncationMode(.middle)
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.xs)
        .help(commit.isMerged ? "The current branch contains this match" : "The current branch does not contain this match")
    }

    private func loadSuggestions() async {
        highlighted = nil
        guard let url = model.url, model.searchQuery != settledQuery else {
            suggestions = []
            return
        }
        settledQuery = nil
        let found = await CommitSearch.suggestions(for: model.searchQuery, mode: model.searchMode, in: url)
        guard !Task.isCancelled else { return }
        suggestions = found
    }

    private func settle(on query: String) {
        settledQuery = query
        suggestions = []
        highlighted = nil
    }

    private func pick(_ suggestion: CommitSearchSuggestion) {
        settle(on: suggestion.query)
        // A name or path is plain text, not a pattern.
        model.searchUseRegex = false
        model.searchQuery = suggestion.query
        fieldFocused = true
        Task { await model.runCommitSearch() }
    }

    /// False when there are no suggestions, so the arrow keys step through the matches.
    private func moveHighlight(by delta: Int) -> Bool {
        guard !suggestions.isEmpty else { return false }
        let current = suggestions.firstIndex { $0.id == highlighted } ?? -1
        let next = min(current + delta, suggestions.count - 1)
        highlighted = next < 0 ? nil : suggestions[next].id
        return true
    }

    private var modeMenu: some View {
        Menu {
            Picker("Search By", selection: $model.searchMode) {
                ForEach(CommitSearchMode.allCases) { mode in
                    Label(mode.title, systemImage: modeSymbol(mode)).tag(mode)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: Space.xs) {
                Image(systemName: modeSymbol(model.searchMode))
                    .font(.scaled(.caption))
                Text(shortModeTitle)
                    .font(.scaled(.callout).weight(.medium))
                    .lineLimit(1)
            }
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .menuStyle(.borderlessButton)
        .frame(width: Zoom.pt(96))
        .help("Choose what to search (Message, Author, SHA, File Path, or Content)")
        .accessibilityLabel("Search mode: \(model.searchMode.title)")
    }

    private var searchField: some View {
        HStack(spacing: Space.xs) {
            TextField(placeholder, text: $model.searchQuery)
                .textFieldStyle(.plain)
                .font(.scaled(.callout))
                .frame(minWidth: 0, maxWidth: .infinity)
                .focused($fieldFocused)
                .accessibilityLabel("Search commits")
                .onSubmit {
                    if let suggestion = suggestions.first(where: { $0.id == highlighted }) {
                        pick(suggestion)
                    } else if model.currentSearchKey != model.lastExecutedSearchKey || !model.hasRunCommitSearch {
                        Task { await model.runCommitSearch() }
                    } else {
                        let reverse = NSEvent.modifierFlags.contains(.shift)
                        model.stepCommitSearch(delta: reverse ? -1 : 1)
                    }
                }
                .onKeyPress(.downArrow) {
                    if !moveHighlight(by: 1) { model.stepCommitSearch(delta: 1) }
                    return .handled
                }
                .onKeyPress(.upArrow) {
                    if !moveHighlight(by: -1) { model.stepCommitSearch(delta: -1) }
                    return .handled
                }

            statusCluster

            Button {
                model.searchQuery = ""
                fieldFocused = true
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.scaled(.caption))
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
            .opacity(model.searchQuery.isEmpty ? 0 : 1)
            .allowsHitTesting(!model.searchQuery.isEmpty)
            .accessibilityHidden(model.searchQuery.isEmpty)
            .help("Clear search text")
            .accessibilityLabel("Clear search text")
        }
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.xs)
        .frame(minWidth: 0, maxWidth: .infinity)
        .background(Surface.editor, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                .strokeBorder(Surface.hairline, lineWidth: 1)
        }
    }

    private var textOptionToggles: some View {
        HStack(spacing: Space.xs) {
            Toggle(isOn: $model.searchCaseSensitive) {
                Text("Aa")
                    .font(.scaled(.caption).weight(.semibold))
            }
            .toggleStyle(.button)
            .controlSize(Zoom.controlSize(.small))
            .disabled(!supportsTextOptions)
            .help("Match case")
            .accessibilityLabel("Case Sensitive")

            Toggle(isOn: $model.searchUseRegex) {
                Text(".*")
                    .font(.scaled(.caption).monospaced().weight(.semibold))
            }
            .toggleStyle(.button)
            .controlSize(Zoom.controlSize(.small))
            .disabled(!supportsTextOptions)
            .help("Use regular expression")
            .accessibilityLabel("Regular Expression")
        }
    }

    @ViewBuilder
    private var statusCluster: some View {
        if model.isSearchingCommitResults {
            ProgressView()
                .controlSize(Zoom.controlSize(.mini))
        } else if let text = matchCounterText {
            Text(text)
                .font(.scaled(.caption).monospacedDigit())
                .foregroundStyle(model.searchResults.isEmpty ? SemanticColor.error : .secondary)
                .lineLimit(1)
                .fixedSize()
        }
    }

    private var stepButtons: some View {
        HStack(spacing: 2) {
            Button {
                model.stepCommitSearch(delta: -1)
            } label: {
                Image(systemName: "chevron.up")
                    .font(.scaled(.caption).weight(.semibold))
            }
            .zoomedButtonStyle(.borderless)
            .controlSize(.small)
            .disabled(model.searchResults.isEmpty)
            .help("Previous match (⌘⇧G)")
            .accessibilityLabel("Previous Match")

            Button {
                model.stepCommitSearch(delta: 1)
            } label: {
                Image(systemName: "chevron.down")
                    .font(.scaled(.caption).weight(.semibold))
            }
            .zoomedButtonStyle(.borderless)
            .controlSize(.small)
            .disabled(model.searchResults.isEmpty)
            .help("Next match (⌘G)")
            .accessibilityLabel("Next Match")
        }
    }

    private var optionsMenu: some View {
        Menu {
            Toggle("Current Branch Only", isOn: $model.searchOnlyCurrentBranch)
            Toggle("Filter Graph to Matches", isOn: $model.searchFilterGraph)

            if !model.recentCommitSearches.isEmpty {
                Divider()
                Menu("Recent Searches") {
                    ForEach(model.recentCommitSearches, id: \.self) { query in
                        Button(query) {
                            settle(on: query)
                            model.searchQuery = query
                            Task { await model.runCommitSearch() }
                        }
                    }
                    Divider()
                    Button("Clear Recent Searches") {
                        model.recentCommitSearches = []
                    }
                }
            }
        } label: {
            Image(systemName: hasActiveOptions ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                .font(.scaled(.callout))
                .foregroundStyle(hasActiveOptions ? Palette.accentText : .secondary)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Search options and recent searches")
        .accessibilityLabel("Search Options")
    }

    private var hasActiveOptions: Bool {
        model.searchOnlyCurrentBranch || model.searchFilterGraph
    }

    private var closeButton: some View {
        Button {
            model.closeCommitSearch()
        } label: {
            Image(systemName: "xmark")
                .font(.scaled(.caption).weight(.semibold))
        }
        .zoomedButtonStyle(.borderless)
        .controlSize(.small)
        .help("Close search (Esc)")
        .accessibilityLabel("Close Search")
    }
}
