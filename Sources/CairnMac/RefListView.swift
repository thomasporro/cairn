import GitCore
import SwiftUI

/// Branches and tags grouped by kind, with a filter once there are too many to scan.
struct RefListView: View {
    private static let filterThreshold = 12

    let badges: [CommitRefBadge]
    /// Set to give each branch and tag its context menu.
    var model: RepoModel?
    var actionHint: (CommitRefBadge) -> String? = { _ in nil }
    var onDoubleClick: ((CommitRefBadge) -> Void)?
    @State private var filter = ""

    private var matches: [CommitRefBadge] {
        filter.isEmpty ? badges : badges.filter { $0.helpText.localizedCaseInsensitiveContains(filter) }
    }

    var body: some View {
        let matches = matches
        VStack(alignment: .leading, spacing: Space.sm) {
            if badges.count > Self.filterThreshold {
                TextField("Filter branches and tags…", text: $filter)
                    .textFieldStyle(.roundedBorder)
            }
            if matches.isEmpty {
                Text("No branch or tag matches the filter.")
                    .foregroundStyle(.secondary)
            } else {
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: Space.xs) {
                        section("Current Branch", .head, in: matches)
                        section("Local Branches", .localBranch, in: matches)
                        section("Remote Branches", .remoteBranch, in: matches)
                        section("Tags", .tag, in: matches)
                        section("Stashes", .stash, in: matches)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: Layout.commitFilesMaxHeight)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ kind: CommitRefKind, in matches: [CommitRefBadge]) -> some View {
        let badges = matches.filter { $0.kind == kind }
        if !badges.isEmpty {
            Section {
                ForEach(badges) { badge in
                    if let onDoubleClick {
                        RefBadgeView(badge: badge, actionHint: actionHint(badge))
                            .onTapGesture(count: 2) { onDoubleClick(badge) }
                            .contextMenu {
                                if let model { BadgeMenu(model: model, badge: badge) }
                            }
                    } else {
                        RefBadgeView(badge: badge)
                    }
                }
            } header: {
                Text("\(title) (\(badges.count.formatted()))")
                    .font(.scaled(.caption).weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.top, Space.xs)
                    .accessibilityAddTraits(.isHeader)
            }
        }
    }
}

/// "+N" after the refs of a History row. Opens all the refs of the commit.
struct MoreRefsButton: View {
    let model: RepoModel
    let count: Int
    let badges: [CommitRefBadge]
    let isSelected: Bool
    @Binding var showsAll: Bool
    let actionHint: (CommitRefBadge) -> String?
    let onDoubleClick: (CommitRefBadge) -> Void

    var body: some View {
        Button { showsAll.toggle() } label: {
            Text("+\(count.formatted())")
                .font(.scaled(.callout).weight(.medium))
                .monospacedDigit()
                .fixedSize()
                .foregroundStyle(isSelected ? AnyShapeStyle(Palette.onAccent) : AnyShapeStyle(.secondary))
                .padding(.horizontal, Space.sm)
                .padding(.vertical, 2)
                .background(Surface.countFill, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show all \(badges.count.formatted()) branches and tags on this commit")
        .accessibilityLabel("Show All Branches and Tags")
        .popover(isPresented: $showsAll, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: Space.md) {
                Text("Branches and Tags")
                    .font(.scaled(.headline))
                RefListView(badges: badges, model: model, actionHint: actionHint) { badge in
                    showsAll = false
                    onDoubleClick(badge)
                }
            }
            .font(.scaled(.callout))
            .padding(Space.lg)
            .frame(width: Layout.compactSheetWidth, alignment: .leading)
            // An action from a context menu can open a sheet, which must not share the window with the popover.
            .onChange(of: model.activeSheet == nil) { _, isClosed in
                if !isClosed { showsAll = false }
            }
        }
    }
}
