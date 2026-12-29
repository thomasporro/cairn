import Foundation

extension Remote {
    /// Where the branches of a pull request are pushed to, and the repository it goes to. They differ for a fork:
    /// when there is a remote named `upstream`, or when this one fetches from another repository than it pushes to.
    func pullRequestEnds(in remotes: [Remote]) -> (source: Remote, base: Remote) {
        var source = self
        if let pushURL, GitHostingService.hostingContext(for: pushURL) != nil { source = Remote(name: name, url: pushURL) }
        guard let own = source.hostingContext else { return (source, source) }
        let base = [remotes.first { $0.name == "upstream" }, self].compactMap(\.self).first {
            guard let context = $0.hostingContext else { return false }
            return context.provider == own.provider && context.webServer == own.webServer
                && context.webURL.path.lowercased() != own.webURL.path.lowercased()
        }
        return (source, base ?? source)
    }
}

/// The host's page for a new pull request, with the branches filled in.
public enum PullRequestPage {
    /// The default branch as the last clone or `git remote set-head` saw it, else `main`, else `master`.
    static func defaultBranch(of remote: String, in repo: URL) async -> String? {
        let prefix = "refs/remotes/\(remote)/"
        let refs = ["HEAD", "main", "master"].map { prefix + $0 }
        let out = (try? await Git.run(["for-each-ref", "--format=%(refname) %(symref)"] + refs, in: repo)) ?? ""
        let found = Dictionary(uniqueKeysWithValues: out.gitLines().map { line in
            let parts = line.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
            return (parts[0], parts.count > 1 ? parts[1] : "")
        })
        if let head = found[refs[0]], head.hasPrefix(prefix) { return String(head.dropFirst(prefix.count)) }
        return refs.dropFirst().first { found[$0] != nil }.map { String($0.dropFirst(prefix.count)) }
    }

    public static func url(for branch: String, on remote: Remote, remotes: [Remote], in repo: URL) async -> URL? {
        let (source, base) = remote.pullRequestEnds(in: remotes), isFork = base != source
        var target = await defaultBranch(of: base.name, in: repo)
        if !isFork, target == branch { target = nil }
        return source.createPullRequestURL(branch: branch, target: target, base: isFork ? base : nil)
    }

    /// The page to offer after a push that created `branch`. nil for the default branch, as in the first push to an empty repository.
    public static func urlAfterPush(of branch: String, to remote: Remote, remotes: [Remote], in repo: URL) async -> URL? {
        let own = "refs/remotes/\(remote.name)/\(branch)", head = "refs/remotes/\(remote.name)/HEAD"
        let refs = try? await Git.run(["for-each-ref", "--count=3", "--format=%(refname)", "refs/remotes/\(remote.name)/"], in: repo)
        guard refs?.gitLines().contains(where: { $0 != own && $0 != head }) == true,
              await defaultBranch(of: remote.name, in: repo) != branch else { return nil }
        return await url(for: branch, on: remote, remotes: remotes, in: repo)
    }
}
