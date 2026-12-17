import GitCore
import SwiftUI

extension RepoModel {
    /// Can take seconds in a repository with many refs, so it runs only when asked.
    func findContainingRefs(of sha: Commit.ID) async {
        guard let repo = url else { return }
        containingRefs = (sha, nil)
        let result: Result<ContainingRefs, any Error>
        do {
            result = .success(try await ContainingRefs.load(for: sha, in: repo))
        } catch {
            result = .failure(error)
        }
        guard !Task.isCancelled, url == repo, containingRefs?.sha == sha else { return }
        containingRefs = (sha, result)
    }
}

/// Popover with the branches and tags that contain a commit.
struct ContainingRefsView: View {
    let model: RepoModel
    let sha: Commit.ID

    private var result: Result<ContainingRefs, any Error>? {
        model.containingRefs?.sha == sha ? model.containingRefs?.result : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Text("Contained in")
                .font(.headline)
            switch result {
            case nil:
                HStack(spacing: Space.sm) {
                    ProgressView().controlSize(.small)
                    Text("Looking up branches and tags…").foregroundStyle(.secondary)
                }
            case .failure(let error)?:
                Label(String(describing: error), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(SemanticColor.error)
                    .textSelection(.enabled)
            case .success(let refs)? where refs.isEmpty:
                Text("No branch or tag contains this commit.")
                    .foregroundStyle(.secondary)
            case .success(let refs)?:
                list(refs)
            }
        }
        .font(.callout)
        .padding(Space.lg)
        .frame(width: Layout.compactSheetWidth, alignment: .leading)
        .task(id: sha) { await model.findContainingRefs(of: sha) }
    }

    private func list(_ refs: ContainingRefs) -> some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: Space.xs) {
                section("Local Branches", refs.localBranches, kind: .localBranch)
                section("Remote Branches", refs.remoteBranches, kind: .remoteBranch)
                section("Tags", refs.tags, kind: .tag)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: Layout.commitFilesMaxHeight)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func section(_ title: String, _ names: [String], kind: CommitRefKind) -> some View {
        if !names.isEmpty {
            Section {
                ForEach(names, id: \.self) { RefBadgeView(name: $0, kind: kind).help($0) }
            } header: {
                Text("\(title) (\(names.count.formatted()))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.top, Space.xs)
                    .accessibilityAddTraits(.isHeader)
            }
        }
    }
}
