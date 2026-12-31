import AppKit
import GitCore
import SwiftUI

/// An item without an icon in a menu where others have one: an empty icon keeps the text of all items on one edge.
/// AppKit only aligns a group by itself when most of its items have an icon.
extension Button where Label == SwiftUI.Label<Text, Image> {
    init(plain title: String, role: ButtonRole? = nil, action: @escaping @MainActor () -> Void) {
        self.init(role: role, action: action) { SwiftUI.Label { Text(title) } icon: { Image(nsImage: .emptyMenuIcon) } }
    }
}

extension Menu where Label == SwiftUI.Label<Text, Image> {
    init(plain title: String, @ViewBuilder content: () -> Content) {
        self.init(content: content) { SwiftUI.Label { Text(title) } icon: { Image(nsImage: .emptyMenuIcon) } }
    }
}

private extension NSImage {
    static let emptyMenuIcon = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ in true }
}

extension View {
    /// Shows the icons of a menu's items, which macOS 27 hides unless asked. Submenus do not inherit it.
    func showsMenuIcons() -> some View {
        labelStyle(.titleAndIcon)
    }

    /// The menu of a badge in a History row, on a right-click or ⌃-click.
    ///
    /// Not `.contextMenu`: that adds to the cost of each row that scrolls in, and inside the row's own menu SwiftUI
    /// shows the badge clicked before. This puts one view on the badge under the pointer and builds the menu on the click.
    func badgeMenu(_ badge: CommitRefBadge, model: RepoModel) -> some View {
        modifier(BadgeMenuModifier(badge: badge, model: model))
    }
}

private struct BadgeMenuModifier: ViewModifier {
    let badge: CommitRefBadge
    let model: RepoModel
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .overlay {
                // Without a menu of its own (a stash), the badge keeps the commit's.
                if isHovered || TestRun.showsAllBadgeMenus, model.refTarget(name: badge.name, kind: badge.kind) != nil {
                    BadgeMenuTarget(badge: badge, model: model).accessibilityHidden(true)
                }
            }
            .onHover { isHovered = $0 }
    }
}

private struct BadgeMenuTarget: NSViewRepresentable {
    let badge: CommitRefBadge
    let model: RepoModel

    final class Target: NSView {
        var makeMenu: (() -> NSMenu)?

        /// Every other event belongs to the badge and its row.
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent,
                  event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
            else { return nil }
            return super.hitTest(point)
        }

        override func menu(for event: NSEvent) -> NSMenu? { makeMenu?() }
    }

    func makeNSView(context: Context) -> Target { Target() }

    func updateNSView(_ view: Target, context: Context) {
        view.makeMenu = { [badge, model] in
            NSHostingMenu(rootView: BadgeMenu(model: model, badge: badge))
        }
    }
}

extension RepoModel {
    enum RefTarget {
        case branch(Branch)
        case tag(Tag)
    }

    /// The branch or tag a badge stands for. Nil for stashes and a detached HEAD.
    func refTarget(name: String, kind: CommitRefKind) -> RefTarget? {
        switch kind {
        case .head, .localBranch: branches.first { $0.isLocal && $0.name == name }.map(RefTarget.branch)
        case .remoteBranch: branches.first { $0.isRemote && $0.name == name }.map(RefTarget.branch)
        case .tag: tags.first { $0.name == name }.map(RefTarget.tag)
        case .stash: nil
        }
    }
}

/// The context menu of one badge, then a submenu for each remote branch folded into it.
struct BadgeMenu: View {
    let model: RepoModel
    let badge: CommitRefBadge

    var body: some View {
        RefMenu(model: model, name: badge.name, kind: badge.kind)
        if !badge.remotes.isEmpty {
            Divider()
            ForEach(badge.remotes, id: \.fullName) { remote in
                RefSubmenu(model: model, name: remote.fullName, kind: .remoteBranch)
            }
        }
    }
}

/// A branch or tag as one row of a menu, with its own actions inside. The current branch has a checkmark.
struct RefSubmenu: View {
    let model: RepoModel
    let name: String
    let kind: CommitRefKind

    var body: some View {
        Menu {
            RefMenu(model: model, name: name, kind: kind)
        } label: {
            Label(name, systemImage: kind == .head ? "checkmark" : kind.iconName)
        }
        .showsMenuIcons()
    }
}

private struct RefMenu: View {
    let model: RepoModel
    let name: String
    let kind: CommitRefKind

    var body: some View {
        switch model.refTarget(name: name, kind: kind) {
        case .branch(let branch): BranchMenu(model: model, b: branch).showsMenuIcons()
        case .tag(let tag): TagMenu(model: model, tag: tag).showsMenuIcons()
        case nil: EmptyView()
        }
    }
}

/// The context menu of a tag, in the sidebar and in History.
struct TagMenu: View {
    let model: RepoModel
    let tag: Tag
    /// In the sidebar: elsewhere these keys act on another row.
    var showsKeys = false

    var body: some View {
        Button(plain: "New Branch…") {
            model.activeSheet = .createBranch(.tag(name: tag.name, sha: tag.sha))
        }
        Button("Checkout (Detached HEAD)", systemImage: "checkmark.circle") {
            Task { await model.checkoutDetached(tag.sha) }
        }
        if !model.remotes.isEmpty {
            Button("Push…", systemImage: "arrow.up.to.line") {
                model.activeSheet = .pushTag(tag)
            }
        }
        if let current = model.currentBranch {
            Button("Merge into \(current.name)…", systemImage: "arrow.triangle.merge") {
                model.activeSheet = .mergeTag(tag)
            }
        }
        Divider()
        Button(plain: "Compare with HEAD") {
            model.activeSheet = .compare(start: tag.sha, end: "HEAD")
        }
        Button(plain: "Export Archive…") {
            model.activeSheet = .archive(revision: tag.sha, label: tag.name)
        }
        BranchFilterMenuItems(model: model, pattern: tag.name, type: .tag)
        let tagActions = model.customActions(for: .tag)
        if !tagActions.isEmpty {
            Menu(plain: "Custom Actions") {
                ForEach(tagActions) { action in
                    Button(action.name) {
                        model.runCustomAction(action, context: model.customActionContext(tag: tag))
                    }
                }
            }
        }
        Divider()
        Menu("Copy", systemImage: "doc.on.doc") {
            Button("Copy Name") { model.copyToPasteboard(tag.name) }
                .fastActionKey(.copySelected, isShown: showsKeys)
            Button("Copy SHA") { model.copyToPasteboard(tag.sha) }
            if let message = tag.message, !message.isEmpty {
                Button("Copy Message") { model.copyToPasteboard(message) }
            }
        }
        Divider()
        Button("Delete…", systemImage: "trash", role: .destructive) {
            model.activeSheet = .deleteTag(tag)
        }
        .fastActionKey(.deleteSidebarItem, isShown: showsKeys)
    }
}

/// Include, exclude or clear a History filter for a branch, tag or folder.
struct BranchFilterMenuItems: View {
    let model: RepoModel
    let pattern: String
    let type: HistoryFilterType

    var body: some View {
        let current = model.filterMode(for: pattern, type: type)
        if current != .included {
            Button(plain: "Include in History") {
                model.setHistoryFilter(pattern: pattern, type: type, mode: .included)
            }
        }
        if current != .excluded {
            Button(plain: "Exclude from History") {
                model.setHistoryFilter(pattern: pattern, type: type, mode: .excluded)
            }
        }
        if current != .none {
            Button(plain: "Clear Filter") {
                model.setHistoryFilter(pattern: pattern, type: type, mode: .none)
            }
        }
    }
}

/// The context menu of a branch, in the sidebar and in History.
struct BranchMenu: View {
    let model: RepoModel
    let b: Branch
    /// In the sidebar: elsewhere these keys act on another row.
    var showsKeys = false

    var body: some View {
        if b.isLocal {
            if b.isCurrent {
                if !model.remotes.isEmpty {
                    Button("Pull…", systemImage: "arrow.down.to.line") { model.activeSheet = .pull }
                    Button("Push…", systemImage: "arrow.up.to.line") { model.activeSheet = .push }
                    Divider()
                }
            } else {
                Button(model.localChanges.isEmpty ? "Checkout" : "Checkout…", systemImage: "checkmark.circle") {
                    model.requestCheckout(b)
                }
                if !model.isCheckedOutAnywhere(b) {
                    Button(plain: "Checkout as Worktree…") {
                        model.activeSheet = .addWorktreeFor(b)
                    }
                }
                if let current = model.currentBranch {
                    Button("Merge into \(current.name)…", systemImage: "arrow.triangle.merge") {
                        model.activeSheet = .merge(b)
                    }
                    Button(plain: "Rebase \(current.name) onto \(b.name)…") {
                        model.activeSheet = .rebase(.branch(b))
                    }
                }
            }
            if !b.isCurrent, let upstream = model.upstreamBranch(of: b), !model.isCheckedOutAnywhere(b) {
                Divider()
                Button(plain: "Fast-Forward to \(upstream.name)") {
                    Task { await model.fastForward(b) }
                }
                .disabled(!(b.ahead == 0 && b.behind > 0))
                Button(plain: "Fetch \(upstream.name) into \(b.name)") {
                    Task { await model.fetchInto(b) }
                }
                .disabled(b.ahead != 0)
            }
            if !b.isCurrent, !model.remotes.isEmpty {
                Button("Push…", systemImage: "arrow.up.to.line") {
                    model.activeSheet = .pushBranch(b)
                }
            }
            if !b.isCurrent { Divider() }
            Button(plain: "New Branch…") {
                model.activeSheet = .createBranch(.branch(b))
            }
            if let flowType = model.gitFlow.branchType(for: b.name) {
                Button(plain: "Finish \(flowType.title)…") {
                    model.activeSheet = .gitFlowFinish(b, flowType)
                }
            }
            Button(plain: "Rename…") {
                model.activeSheet = .renameBranch(b)
            }
            .fastActionKey(.renameBranch, isShown: showsKeys)
            if !model.remotes.isEmpty || !b.upstream.isEmpty {
                Button(plain: "Set Upstream…") {
                    model.activeSheet = .setUpstream(b)
                }
            }
            Divider()
            if !b.isCurrent {
                Button(plain: "Compare with HEAD") {
                    model.activeSheet = .compare(start: b.ref, end: "HEAD")
                }
            }
            if !b.upstream.isEmpty, !b.isUpstreamGone {
                Button(plain: "Compare with Upstream") {
                    model.activeSheet = .compare(start: b.upstream, end: b.ref)
                }
            }
            if let item = model.pullRequestsByBranch[b.ref] {
                Button(plain: "Open Pull Request \(item.reference)") { model.openPullRequest(item) }
            }
            if let title = model.createPullRequestTitle(for: b) {
                Button(plain: title) {
                    model.createPullRequest(from: b)
                }
                .modifierKeyAlternate(.option) {
                    if model.pullRequestRoute(from: b) != nil, model.pullRequestSource(of: b) != nil {
                        Button(plain: title.replacingOccurrences(of: "…", with: " in Browser")) { model.createPullRequestInBrowser(from: b) }
                    }
                }
            }
            branchFilterMenuItems(pattern: b.ref, type: .localBranch)
            Divider()
            Button("Copy Name", systemImage: "doc.on.doc") {
                model.copyToPasteboard(b.name)
            }
            .fastActionKey(.copySelected, isShown: showsKeys)
            Button(plain: "Export Archive…") {
                model.activeSheet = .archive(revision: b.ref, label: b.name)
            }
            let branchActions = model.customActions(for: .branch)
            if !branchActions.isEmpty {
                Menu(plain: "Custom Actions") {
                    ForEach(branchActions) { action in
                        Button(action.name) {
                            model.runCustomAction(action, context: model.customActionContext(branch: b))
                        }
                    }
                }
            }
            Divider()
            if !b.isCurrent {
                Button("Delete…", systemImage: "trash", role: .destructive) {
                    model.activeSheet = .deleteBranches(DeleteBranchesRequest(branches: [b], allowMultiSelect: false))
                }
                .fastActionKey(.deleteSidebarItem, isShown: showsKeys)
            }
            if model.branches.filter({ !$0.isCurrent }).count > 1 {
                Button(plain: "Delete Multiple Branches…", role: .destructive) {
                    model.activeSheet = .deleteBranches(DeleteBranchesRequest(branches: b.isCurrent ? [] : [b], allowMultiSelect: true))
                }
            }
        } else {
            Button("Checkout…", systemImage: "checkmark.circle") {
                model.requestCheckout(b)
            }
            if let pair = b.remoteAndBranch, !model.branches.contains(where: { $0.isLocal && $0.name == pair.branch }) {
                Button(plain: "Checkout as Worktree…") {
                    model.activeSheet = .addWorktreeFor(b)
                }
            }
            if let current = model.currentBranch {
                Button("Merge into \(current.name)…", systemImage: "arrow.triangle.merge") {
                    model.activeSheet = .merge(b)
                }
                Button(plain: "Rebase \(current.name) onto \(b.name)…") {
                    model.activeSheet = .rebase(.branch(b))
                }
            }
            Button(plain: "New Branch…") {
                model.activeSheet = .createBranch(.branch(b))
            }
            if let flowType = model.gitFlow.branchType(for: b.name) {
                Button(plain: "Finish \(flowType.title)…") {
                    model.activeSheet = .gitFlowFinish(b, flowType)
                }
            }
            Divider()
            Button(plain: "Compare with HEAD") {
                model.activeSheet = .compare(start: b.ref, end: "HEAD")
            }
            if let item = model.pullRequestsByBranch[b.ref] {
                Button(plain: "Open Pull Request \(item.reference)") { model.openPullRequest(item) }
            }
            if let title = model.createPullRequestTitle(for: b) {
                Button(plain: title) {
                    model.createPullRequest(from: b)
                }
                .modifierKeyAlternate(.option) {
                    if model.pullRequestRoute(from: b) != nil, model.pullRequestSource(of: b) != nil {
                        Button(plain: title.replacingOccurrences(of: "…", with: " in Browser")) { model.createPullRequestInBrowser(from: b) }
                    }
                }
            }
            branchFilterMenuItems(pattern: b.ref, type: .remoteBranch)
            Divider()
            Button("Copy Name", systemImage: "doc.on.doc") {
                model.copyToPasteboard(b.name)
            }
            .fastActionKey(.copySelected, isShown: showsKeys)
            Button(plain: "Export Archive…") {
                model.activeSheet = .archive(revision: b.ref, label: b.name)
            }
            let branchActions = model.customActions(for: .branch)
            if !branchActions.isEmpty {
                Menu(plain: "Custom Actions") {
                    ForEach(branchActions) { action in
                        Button(action.name) {
                            model.runCustomAction(action, context: model.customActionContext(branch: b))
                        }
                    }
                }
            }
            Divider()
            Button("Delete…", systemImage: "trash", role: .destructive) {
                model.activeSheet = .deleteBranches(DeleteBranchesRequest(branches: [b], allowMultiSelect: false))
            }
            .fastActionKey(.deleteSidebarItem, isShown: showsKeys)
            if model.branches.filter({ !$0.isCurrent }).count > 1 {
                Button(plain: "Delete Multiple Branches…", role: .destructive) {
                    model.activeSheet = .deleteBranches(DeleteBranchesRequest(branches: [b], allowMultiSelect: true))
                }
            }
        }
    }

    private func branchFilterMenuItems(pattern: String, type: HistoryFilterType) -> some View {
        BranchFilterMenuItems(model: model, pattern: pattern, type: type)
    }
}
