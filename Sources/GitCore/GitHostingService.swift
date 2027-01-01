import Foundation

/// Major Git hosting services supported by Cairn for web navigation, pull requests,
/// commit links, and provider-backed author avatars.
public enum GitHostingProvider: String, CaseIterable, Codable, Hashable, Sendable {
    case github
    case gitlab
    case azureDevOps
    case bitbucket
    case codeberg
    case gitea
    case gitee
    case sourcehut
    case awsCodeCommit

    /// What the host calls it, for menus and titles.
    public var pullRequestNoun: String { self == .gitlab ? "Merge Request" : "Pull Request" }
}

/// Parsed hosting metadata for a Git remote URL.
public struct GitHostingContext: Hashable, Sendable {
    public let provider: GitHostingProvider
    /// Canonical web host (e.g. `dev.azure.com`, `github.com`, `gitlab.example.com`).
    public let webHost: String
    /// Browser-openable repository URL.
    public let webURL: URL
    /// Organization or workspace name (for Azure DevOps, GitHub, Bitbucket, etc.).
    public let organization: String?
    /// Project name (used by Azure DevOps).
    public let project: String?
    /// Repository name.
    public let repository: String?

    /// Stable key used to scope provider-assisted avatar lookups.
    public var cacheKey: String {
        "\(provider.rawValue):\(webServer):\(organization ?? "")"
    }

    /// `webHost` with the port of `webURL`: another port is another server, which must not get the token.
    public var webServer: String {
        webURL.port.map { HostingAccount.normalizeHost("\(webHost):\($0)") } ?? webHost
    }

    public init(
        provider: GitHostingProvider,
        webHost: String,
        webURL: URL,
        organization: String? = nil,
        project: String? = nil,
        repository: String? = nil
    ) {
        self.provider = provider
        self.webHost = webHost
        self.webURL = webURL
        self.organization = organization
        self.project = project
        self.repository = repository
    }
}

/// Parses Git remote URLs (HTTPS, SCP-style SSH, `ssh://`, `git://`) into browser URLs,
/// pull/merge request URLs, commit URLs, and hosting provider metadata.
public enum GitHostingService: Sendable {
    /// Browser-openable web URL for a Git remote URL.
    public static func visitURL(for remoteURL: String) -> URL? {
        guard let parsed = parseRawRemote(remoteURL) else { return nil }
        let host = parsed.isSSH ? SSHAlias.resolve(parsed.host) : parsed.host
        return normalizedWebURL(host: host, path: parsed.path, scheme: parsed.scheme, port: parsed.port)
    }

    /// Detects the hosting service and structured metadata for a Git remote URL.
    public static func hostingContext(for remoteURL: String) -> GitHostingContext? {
        guard let webURL = visitURL(for: remoteURL),
              let host = webURL.host?.lowercased() else {
            return nil
        }

        let segments = webURL.path
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)

        // Azure DevOps: dev.azure.com/{org}/{project}/_git/{repo}
        if host == "dev.azure.com" || host.hasSuffix(".dev.azure.com") {
            let org = segments.first
            // The address leaves out the project when the repository has the same name.
            let project = segments.count >= 2 ? (segments[1] == "_git" ? segments.last : segments[1]) : nil
            let repo: String? = {
                if let gitIdx = segments.firstIndex(of: "_git"), gitIdx + 1 < segments.count {
                    return segments[gitIdx + 1]
                }
                return segments.last
            }()
            return GitHostingContext(
                provider: .azureDevOps,
                webHost: host,
                webURL: webURL,
                organization: org,
                project: project,
                repository: repo
            )
        }

        // Legacy Azure DevOps: {org}.visualstudio.com/[DefaultCollection/]{project}/_git/{repo}
        if host.hasSuffix(".visualstudio.com") {
            let org = String(host.dropLast(".visualstudio.com".count))
            let filtered = segments.first?.lowercased() == "defaultcollection" ? Array(segments.dropFirst()) : segments
            let project = filtered.first == "_git" ? filtered.last : filtered.first
            let repo: String? = {
                if let gitIdx = filtered.firstIndex(of: "_git"), gitIdx + 1 < filtered.count {
                    return filtered[gitIdx + 1]
                }
                return filtered.last
            }()
            return GitHostingContext(
                provider: .azureDevOps,
                webHost: host,
                webURL: webURL,
                organization: org.isEmpty ? nil : org,
                project: project,
                repository: repo
            )
        }

        if host == "github.com" || host.hasSuffix(".github.com") || host.hasPrefix("github.") {
            return GitHostingContext(
                provider: .github,
                webHost: host,
                webURL: webURL,
                organization: segments.first,
                repository: segments.count >= 2 ? segments[1] : nil
            )
        }

        if host.contains("gitlab") {
            return GitHostingContext(
                provider: .gitlab,
                webHost: host,
                webURL: webURL,
                organization: segments.first,
                repository: segments.last
            )
        }

        if host == "bitbucket.org" || host.contains("bitbucket") {
            return GitHostingContext(
                provider: .bitbucket,
                webHost: host,
                webURL: webURL,
                organization: segments.first,
                repository: segments.count >= 2 ? segments[1] : nil
            )
        }

        if host == "codeberg.org" {
            return GitHostingContext(
                provider: .codeberg,
                webHost: host,
                webURL: webURL,
                organization: segments.first,
                repository: segments.count >= 2 ? segments[1] : nil
            )
        }

        if host == "gitea.org" || host.contains("gitea") || host.contains("forgejo") {
            return GitHostingContext(
                provider: .gitea,
                webHost: host,
                webURL: webURL,
                organization: segments.first,
                repository: segments.count >= 2 ? segments[1] : nil
            )
        }

        if host == "gitee.com" {
            return GitHostingContext(
                provider: .gitee,
                webHost: host,
                webURL: webURL,
                organization: segments.first,
                repository: segments.count >= 2 ? segments[1] : nil
            )
        }

        if host == "git.sr.ht" {
            return GitHostingContext(
                provider: .sourcehut,
                webHost: host,
                webURL: webURL,
                organization: segments.first,
                repository: segments.count >= 2 ? segments[1] : nil
            )
        }

        if host.hasSuffix(".console.aws.amazon.com"), webURL.path.contains("/codesuite/codecommit/") {
            let repo: String? = {
                if let idx = segments.firstIndex(of: "repositories"), idx + 1 < segments.count {
                    return segments[idx + 1]
                }
                return nil
            }()
            return GitHostingContext(
                provider: .awsCodeCommit,
                webHost: host,
                webURL: webURL,
                repository: repo
            )
        }

        return nil
    }

    /// The host's page for a new pull/merge request from `branch`. Without `target` the host picks its default branch.
    /// `base` is the repository it goes to when `remoteURL` is a fork; `target` is a branch of `base` then.
    public static func createPullRequestURL(for remoteURL: String, branch: String, target: String? = nil, base: String? = nil) -> URL? {
        guard let context = hostingContext(for: remoteURL) else { return nil }
        func page(_ url: URL) -> String { url.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
        func path(_ name: String) -> String { name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name }
        let baseStr = page(context.webURL)
        let pathEncoded = path(branch)
        let queryEncoded = encodeQueryValue(branch)
        let parent = base.flatMap(hostingContext(for:))
        func targetQuery(_ name: String) -> String { target.map { "&\(name)=\(encodeQueryValue($0))" } ?? "" }

        switch context.provider {
        case .github:
            // Without the target: with it, the page of a fork stays in the fork instead of going to its parent.
            return URL(string: "\(baseStr)/compare/\(pathEncoded)?expand=1")
        case .gitlab:
            return URL(string: "\(baseStr)/-/merge_requests/new?merge_request%5Bsource_branch%5D=\(queryEncoded)"
                + targetQuery("merge_request%5Btarget_branch%5D"))
        case .azureDevOps:
            return URL(string: "\(baseStr)/pullrequestcreate?sourceRef=\(queryEncoded)" + (parent == nil ? targetQuery("targetRef") : ""))
        case .bitbucket:
            return URL(string: "\(baseStr)/pull-requests/new?source=\(queryEncoded)" + (parent == nil ? targetQuery("dest") : ""))
        case .codeberg, .gitea:
            // On the page of a fork it would stay in the fork.
            let from = target.map { "\(path($0))..." } ?? ""
            let owner = parent == nil ? "" : "\(context.organization ?? "")/\(context.repository ?? ""):"
            return URL(string: "\(parent.map { page($0.webURL) } ?? baseStr)/compare/\(from)\(path(owner))\(pathEncoded)?expand=1")
        case .gitee:
            // Its parameter for the target is not documented.
            return URL(string: "\(baseStr)/pulls/new?source=\(queryEncoded)")
        case .awsCodeCommit:
            let repoBase = baseStr.hasSuffix("/browse") ? String(baseStr.dropLast("/browse".count)) : baseStr
            let branches = target.map { "/refs/heads/\(path($0))/.../refs/heads/\(pathEncoded)" } ?? ""
            return URL(string: "\(repoBase)/pull-requests/new\(branches)")
        case .sourcehut:
            return nil
        }
    }

    /// Browser URL for a specific commit SHA on the remote's hosting service.
    public static func commitURL(for remoteURL: String, sha: String) -> URL? {
        guard let context = hostingContext(for: remoteURL), !sha.isEmpty else { return nil }
        let baseStr = context.webURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        switch context.provider {
        case .github, .codeberg, .gitea, .gitee:
            return URL(string: "\(baseStr)/commit/\(sha)")
        case .gitlab:
            return URL(string: "\(baseStr)/-/commit/\(sha)")
        case .azureDevOps:
            return URL(string: "\(baseStr)/commit/\(sha)")
        case .bitbucket:
            return URL(string: "\(baseStr)/commits/\(sha)")
        case .sourcehut:
            return URL(string: "\(baseStr)/commit/\(sha)")
        case .awsCodeCommit:
            let repoBase = baseStr.hasSuffix("/browse") ? String(baseStr.dropLast("/browse".count)) : baseStr
            return URL(string: "\(repoBase)/commit/\(sha)")
        }
    }

    // MARK: - Raw Remote Parsing

    private struct RawRemote {
        let scheme: String
        let host: String
        let port: Int?
        let path: String
        let isSSH: Bool
    }

    /// The server as written in an SSH address, which can be a name from `~/.ssh/config`.
    static func sshHost(of remoteURL: String) -> String? {
        parseRawRemote(remoteURL).flatMap { $0.isSSH ? $0.host : nil }
    }

    private static func parseRawRemote(_ remoteURL: String) -> RawRemote? {
        let trimmed = remoteURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // HTTP / HTTPS / git:// / ssh://
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://")
            || trimmed.hasPrefix("ssh://") || trimmed.hasPrefix("git://")
        {
            let noGit = trimmed.hasSuffix(".git") ? String(trimmed.dropLast(4)) : trimmed
            guard let comps = URLComponents(string: noGit),
                  let host = comps.host, !host.isEmpty else {
                return nil
            }
            let scheme = (comps.scheme?.lowercased() == "http") ? "http" : "https"
            let port: Int? = {
                if comps.scheme?.lowercased() == "ssh" || comps.scheme?.lowercased() == "git" { return nil }
                if comps.port == 80 || comps.port == 443 { return nil }
                return comps.port
            }()
            let path = comps.percentEncodedPath
            guard !path.isEmpty, path != "/" else { return nil }
            return RawRemote(scheme: scheme, host: host, port: port, path: path, isSSH: comps.scheme?.lowercased() == "ssh")
        }

        // SCP-style SSH: [user@]host:path(.git)
        if let at = trimmed.firstIndex(of: "@"),
           let colon = trimmed[at...].firstIndex(of: ":"),
           !trimmed.contains("://")
        {
            let host = String(trimmed[trimmed.index(after: at)..<colon])
            var path = String(trimmed[trimmed.index(after: colon)...])
            if path.hasSuffix(".git") { path = String(path.dropLast(4)) }
            guard !host.isEmpty, !path.isEmpty else { return nil }
            let normalizedPath = path.hasPrefix("/") ? path : "/\(path)"
            return RawRemote(scheme: "https", host: host, port: nil, path: normalizedPath, isSSH: true)
        }

        return nil
    }

    private static func normalizedWebURL(host: String, path: String, scheme: String, port: Int?) -> URL? {
        let lowerHost = host.lowercased()

        // Azure DevOps SSH: git@ssh.dev.azure.com:v3/{org}/{project}/{repo}
        if lowerHost == "ssh.dev.azure.com" {
            let trimmedPath = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let parts = trimmedPath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
            if parts.count >= 4, parts[0] == "v3" {
                let org = parts[1]
                let project = parts[2]
                let repo = parts[3...].joined(separator: "/")
                return buildURL(scheme: "https", host: "dev.azure.com", port: nil, percentEncodedPath: "/\(org)/\(project)/_git/\(repo)")
            }
        }

        // Legacy Azure DevOps SSH: org@vs-ssh.visualstudio.com:v3/{org}/{project}/{repo}
        if lowerHost == "vs-ssh.visualstudio.com" {
            let trimmedPath = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let parts = trimmedPath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
            if parts.count >= 4, parts[0] == "v3" {
                let org = parts[1]
                let project = parts[2]
                let repo = parts[3...].joined(separator: "/")
                return buildURL(scheme: "https", host: "\(org).visualstudio.com", port: nil, percentEncodedPath: "/\(project)/_git/\(repo)")
            }
        }

        // AWS CodeCommit: git-codecommit.{region}.amazonaws.com/v1/repos/{repo}
        if lowerHost.hasPrefix("git-codecommit."), lowerHost.hasSuffix(".amazonaws.com") {
            let region = lowerHost
                .dropFirst("git-codecommit.".count)
                .dropLast(".amazonaws.com".count)
            let parts = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
            if !region.isEmpty, parts.count >= 3, parts[0] == "v1", parts[1] == "repos" {
                let repo = parts[2]
                return buildURL(
                    scheme: "https",
                    host: "\(region).console.aws.amazon.com",
                    port: nil,
                    percentEncodedPath: "/codesuite/codecommit/repositories/\(repo)/browse"
                )
            }
        }

        // Hosts with a name of their own for SSH, such as SSH over port 443.
        let webHost = ["ssh.bitbucket.org": "bitbucket.org", "ssh.github.com": "github.com", "altssh.gitlab.com": "gitlab.com"][lowerHost] ?? host
        return buildURL(scheme: scheme, host: webHost, port: port, percentEncodedPath: path)
    }

    private static func buildURL(scheme: String, host: String, port: Int?, percentEncodedPath: String) -> URL? {
        var comps = URLComponents()
        comps.scheme = scheme
        comps.host = host
        comps.port = port
        // If the path already contains valid percent escapes (e.g. %20 from HTTPS URLs), keep them;
        // otherwise assign to `.path` so raw spaces/unicode in SCP paths are encoded safely.
        if percentEncodedPath.contains("%") {
            comps.percentEncodedPath = percentEncodedPath
        } else {
            comps.path = percentEncodedPath
        }
        return comps.url
    }

    private static func encodeQueryValue(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
