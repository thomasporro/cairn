import GitCore
import SwiftUI

/// Says what History is limited to, so missing commits are never a surprise.
struct HistoryFilterBar: View {
    let model: RepoModel

    static func isNeeded(for model: RepoModel) -> Bool {
        let options = model.uiState.historyOptions
        return options.focusOnCurrentBranch || !model.uiState.historyFilters.isEmpty
            || options.showLostCommits || options.firstParentOnly || options.decoratedOnly
    }

    private var options: HistoryOptions { model.uiState.historyOptions }

    var body: some View {
        HStack(spacing: Space.sm) {
            if options.focusOnCurrentBranch {
                focusSummary
            } else {
                filters
            }
        }
        .padding(.horizontal, Space.md)
        .frame(height: Layout.historyHeaderHeight + Space.xs)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    @ViewBuilder
    private var focusSummary: some View {
        Label(focusTitle, systemImage: "scope")
            .font(.scaled(.caption).weight(.medium))
            .foregroundStyle(Palette.accentText)
            .lineLimit(1)
            .truncationMode(.middle)
            .help("History shows the current branch and its upstream: first parents, and only commits with a branch or tag")
        if !model.uiState.historyFilters.isEmpty {
            Text("Filters paused")
                .font(.scaled(.caption))
                .foregroundStyle(.secondary)
                .fixedSize()
        }
        Spacer(minLength: Space.xs)
        Button("Show All") { model.setHistoryOption(\.focusOnCurrentBranch, false) }
            .zoomedButtonStyle(.borderless)
            .controlSize(.small)
            .help("Turn off Focus on Current Branch")
    }

    private var focusTitle: String {
        guard let branch = model.currentBranch else { return "Focused on HEAD" }
        guard let upstream = branch.upstreamRemoteAndBranch, !branch.isUpstreamGone else {
            return "Focused on \(branch.name)"
        }
        return "Focused on \(branch.name) and \(upstream.remote)/\(upstream.branch)"
    }

    @ViewBuilder
    private var filters: some View {
        Text("Filtered by:")
            .font(.scaled(.caption))
            .foregroundStyle(.secondary)
            .fixedSize()

        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Space.xs) {
                ForEach(model.uiState.historyFilters) { filter in
                    let isMissing = model.liveRefs?.isValid(filter) == false
                    chip(
                        filter.displayName,
                        icon: filter.mode == .included ? "eye.fill" : "eye.slash",
                        isWarning: filter.mode == .excluded || isMissing,
                        isMissing: isMissing
                    ) {
                        model.removeHistoryFilter(pattern: filter.pattern, type: filter.type)
                    }
                }
                if options.showLostCommits {
                    chip("Lost commits", icon: "clock.arrow.circlepath") { model.setHistoryOption(\.showLostCommits, false) }
                }
                if options.firstParentOnly {
                    chip("First parent only", icon: "arrow.down") { model.setHistoryOption(\.firstParentOnly, false) }
                }
                if options.decoratedOnly {
                    chip("Decorated commits only", icon: "tag") { model.setHistoryOption(\.decoratedOnly, false) }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)

        Spacer(minLength: Space.xs)

        Button("Clear Filters") { model.clearHistoryFilters() }
            .zoomedButtonStyle(.borderless)
            .controlSize(.small)
    }

    private func chip(
        _ title: String,
        icon: String,
        isWarning: Bool = false,
        isMissing: Bool = false,
        remove: @escaping () -> Void
    ) -> some View {
        HStack(spacing: Space.xs) {
            Image(systemName: isMissing ? "exclamationmark.triangle" : icon)
                .font(.scaled(.caption2))
                .accessibilityHidden(true)
            Text(isMissing ? "\(title) (not found)" : title)
                .font(.scaled(.caption).weight(.medium))
                .lineLimit(1)
                .help(isMissing ? "No branch or tag matches this filter now. It works again if one comes back." : "")
            Button(action: remove) {
                Image(systemName: "xmark")
                    .font(.scaled(.caption2))
            }
            .buttonStyle(.plain)
            .help("Remove filter")
            .accessibilityLabel("Remove \(title) filter")
        }
        .padding(.horizontal, Space.xs)
        .padding(.vertical, 2)
        .foregroundStyle(isWarning ? SemanticColor.warning : Palette.accentText)
        .background(
            isWarning ? Surface.warningFill : Surface.refFill,
            in: RoundedRectangle(cornerRadius: Radius.badge, style: .continuous)
        )
    }
}

/// View > History: which commits are listed and in what order.
struct HistoryOptionsMenu: View {
    let repo: RepoModel?

    var body: some View {
        Toggle("Focus on Current Branch", isOn: binding(\.focusOnCurrentBranch))
        Menu("Show in History") {
            Toggle("Lost Commits", isOn: binding(\.showLostCommits))
                .disabled(isFocused)
            Toggle("First Parent Only", isOn: binding(\.firstParentOnly))
                .disabled(isFocused)
            Toggle("Decorated Commits Only", isOn: binding(\.decoratedOnly))
                .disabled(isFocused)
        }
        Picker("Order Commits By", selection: binding(\.topologicalOrder)) {
            Text("Date").tag(false)
            Text("Topology").tag(true)
        }
    }

    private var isFocused: Bool { repo?.uiState.historyOptions.focusOnCurrentBranch == true }

    private func binding(_ option: WritableKeyPath<HistoryOptions, Bool>) -> Binding<Bool> {
        Binding(
            get: { repo?.uiState.historyOptions[keyPath: option] ?? false },
            set: { repo?.setHistoryOption(option, $0) }
        )
    }
}
