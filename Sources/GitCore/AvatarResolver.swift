import CryptoKit
import Foundation

/// Resolves commit author emails to avatar URLs (GitHub noreply and Gravatar) and cache keys.
public enum AvatarResolver: Sendable {
    /// Trims whitespace and lowercases an email address for hashing and cache lookup.
    public static func normalizeEmail(_ email: String) -> String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Lowercase MD5 hex digest of the normalized email, matching Gravatar and SourceGit cache keys.
    public static func emailMD5(_ email: String) -> String {
        let normalized = normalizeEmail(email)
        let digest = Insecure.MD5.hash(data: Data(normalized.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Disk cache filename for an email, or `nil` when the email is empty.
    public static func cacheFilename(for email: String) -> String? {
        let normalized = normalizeEmail(email)
        guard !normalized.isEmpty else { return nil }
        return emailMD5(normalized)
    }

    /// Returns the avatar image URL for a commit author email, or `nil` if the email cannot be resolved.
    ///
    /// Matches SourceGit's `AvatarManager`:
    /// - GitHub noreply emails (`12345+user@users.noreply.github.com`, `user@users.noreply.github.com`)
    ///   resolve to `avatars.githubusercontent.com`.
    /// - All other emails resolve to Gravatar with `d=404` so missing avatars fall back to monograms.
    public static func avatarURL(for email: String, size: Int = 128) -> URL? {
        let normalized = normalizeEmail(email)
        guard !normalized.isEmpty, normalized.contains("@") else { return nil }

        let clampedSize = max(16, min(size, 512))

        if let githubURL = gitHubAvatarURL(forNormalizedEmail: normalized, size: clampedSize) {
            return githubURL
        }

        let md5 = emailMD5(normalized)
        return URL(string: "https://www.gravatar.com/avatar/\(md5)?s=\(clampedSize)&d=404")
    }

    /// Libravatar fallback URL (`d=404` so missing avatars fall back to monograms).
    public static func libravatarURL(for email: String, size: Int = 128) -> URL? {
        let normalized = normalizeEmail(email)
        guard !normalized.isEmpty, normalized.contains("@") else { return nil }
        let clampedSize = max(16, min(size, 512))
        let md5 = emailMD5(normalized)
        return URL(string: "https://seccdn.libravatar.org/avatar/\(md5)?s=\(clampedSize)&d=404")
    }

    /// Provider-specific identity/avatar lookup endpoint when Gravatar has no avatar for `email`.
    public static func providerLookupURL(for email: String, context: GitHostingContext, size: Int = 128) -> URL? {
        let normalized = normalizeEmail(email)
        guard !normalized.isEmpty, normalized.contains("@") else { return nil }
        let clampedSize = max(16, min(size, 512))
        let encodedEmail = encodeQueryValue(normalized)

        switch context.provider {
        case .azureDevOps:
            guard let org = context.organization, !org.isEmpty else { return nil }
            if context.webHost.hasSuffix(".visualstudio.com") {
                return URL(string: "https://\(org).vssps.visualstudio.com/_apis/identities?searchFilter=General&filterValue=\(encodedEmail)&queryMembership=None&api-version=7.1")
            }
            return URL(string: "https://vssps.dev.azure.com/\(org)/_apis/identities?searchFilter=General&filterValue=\(encodedEmail)&queryMembership=None&api-version=7.1")
        case .gitlab:
            return URL(string: "https://\(context.webServer)/api/v4/avatar?email=\(encodedEmail)&size=\(clampedSize)")
        case .github:
            return URL(string: "\(gitHubAPIBase(context))/search/users?q=\(encodedEmail)+in:email&per_page=1")
        case .codeberg, .gitea:
            return URL(string: "https://\(context.webServer)/api/v1/users/search?q=\(encodedEmail)&limit=1")
        case .gitee:
            return URL(string: "https://gitee.com/api/v5/search/users?q=\(encodedEmail)&per_page=1")
        case .bitbucket, .sourcehut, .awsCodeCommit:
            return nil
        }
    }

    /// Azure DevOps GraphProfile avatar URL for a resolved `subjectDescriptor`.
    /// Note: `_apis/GraphProfile/MemberAvatars` is served from `dev.azure.com` (not `vssps.dev.azure.com`).
    public static func azureDevOpsAvatarURL(subjectDescriptor: String, context: GitHostingContext) -> URL? {
        guard context.provider == .azureDevOps,
              let org = context.organization, !org.isEmpty,
              !subjectDescriptor.isEmpty,
              let encoded = subjectDescriptor.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return nil
        }
        if context.webHost.hasSuffix(".visualstudio.com") {
            return URL(string: "https://\(org).visualstudio.com/_apis/GraphProfile/MemberAvatars/\(encoded)?size=small")
        }
        return URL(string: "https://dev.azure.com/\(org)/_apis/GraphProfile/MemberAvatars/\(encoded)?size=small")
    }

    /// Azure DevOps legacy IdentityImage avatar URL for a resolved identity `id`.
    public static func azureDevOpsIdentityImageURL(identityID: String, context: GitHostingContext) -> URL? {
        guard context.provider == .azureDevOps,
              let org = context.organization, !org.isEmpty,
              !identityID.isEmpty else {
            return nil
        }
        let encoded = encodeQueryValue(identityID)
        if context.webHost.hasSuffix(".visualstudio.com") {
            return URL(string: "https://\(org).visualstudio.com/_api/_common/IdentityImage?id=\(encoded)")
        }
        return URL(string: "https://dev.azure.com/\(org)/_api/_common/IdentityImage?id=\(encoded)")
    }

    /// Azure DevOps Git Commits API fallback URL (`includeUserImageUrl=true`) supporting both
    /// `dev.azure.com` and legacy `*.visualstudio.com` hosts.
    public static func azureDevOpsCommitsURL(email: String, context: GitHostingContext) -> URL? {
        guard context.provider == .azureDevOps,
              let org = context.organization, !org.isEmpty,
              let project = context.project, !project.isEmpty,
              let repo = context.repository, !repo.isEmpty,
              let encodedProject = project.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let encodedRepo = repo.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return nil
        }
        let normalized = normalizeEmail(email)
        guard !normalized.isEmpty else { return nil }
        let encodedEmail = encodeQueryValue(normalized)
        let base = context.webHost.hasSuffix(".visualstudio.com")
            ? "https://\(org).visualstudio.com"
            : "https://dev.azure.com/\(org)"
        return URL(string: "\(base)/\(encodedProject)/_apis/git/repositories/\(encodedRepo)/commits?searchCriteria.includeUserImageUrl=true&searchCriteria.author=\(encodedEmail)&searchCriteria.$top=1&api-version=7.1")
    }

    /// The newest commit of `email` in the repository. GitHub names its user there also when the email is
    /// private, which the user search cannot find.
    public static func gitHubCommitsURL(email: String, context: GitHostingContext) -> URL? {
        guard context.provider == .github,
              let owner = context.organization, !owner.isEmpty,
              let repo = context.repository, !repo.isEmpty,
              let encodedOwner = owner.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let encodedRepo = repo.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return nil
        }
        let normalized = normalizeEmail(email)
        guard !normalized.isEmpty else { return nil }
        return URL(string: "\(gitHubAPIBase(context))/repos/\(encodedOwner)/\(encodedRepo)/commits?author=\(encodeQueryValue(normalized))&per_page=1")
    }

    private static func gitHubAPIBase(_ context: GitHostingContext) -> String {
        context.webHost == "github.com" ? "https://api.github.com" : "https://\(context.webServer)/api/v3"
    }

    private static func encodeQueryValue(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private static func gitHubAvatarURL(forNormalizedEmail email: String, size: Int) -> URL? {
        // Mirror SourceGit `AvatarManager.cs`: `noreply@github.com` resolves to GitHub's own avatar.
        if email == "noreply@github.com" {
            return URL(string: "https://avatars.githubusercontent.com/github?s=\(size)")
        }

        let parts = email.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let localPart = String(parts[0])
        let domain = String(parts[1])

        // Match subdomains of github.com (e.g. users.noreply.github.com), not bare github.com.
        guard domain.hasSuffix(".github.com"), domain.count > ".github.com".count else {
            return nil
        }

        if let plusIndex = localPart.firstIndex(of: "+") {
            let prefix = localPart[..<plusIndex]
            if !prefix.isEmpty, prefix.allSatisfy(\.isNumber) {
                return URL(string: "https://avatars.githubusercontent.com/u/\(prefix)?s=\(size)")
            }
        }

        var username = localPart
        if username.hasSuffix("[bot]") {
            username = String(username.dropLast(5))
        }
        guard !username.isEmpty,
              let encoded = username.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return nil
        }
        return URL(string: "https://avatars.githubusercontent.com/\(encoded)?s=\(size)")
    }
}
