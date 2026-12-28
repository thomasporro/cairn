import AppKit
import Foundation
import GitCore
import ImageIO

/// Fetches, decodes, and caches author avatars across Gravatar, Libravatar, and major Git hosting
/// services (GitHub, Azure DevOps, GitLab, Codeberg, Gitea/Forgejo, Gitee, Bitbucket) with an
/// in-memory cache, request deduplication, and disk cache under `~/Library/Caches/Cairn/avatars`.
@MainActor
final class AvatarStore {
    static let shared = AvatarStore()

    private enum Entry {
        case image(NSImage)
        case missing(checkedContexts: Set<String>)
    }

    private struct InFlightEntry {
        let id: UUID
        let task: Task<CGImage?, Never>
    }

    private let maxMemoryEntries = 512
    private var cache: [String: Entry] = [:]
    private var cacheOrder: [String] = []
    private var inFlight: [String: InFlightEntry] = [:]
    private let fetcher: AvatarFetcher
    private let isDisabled: Bool

    init(cacheDirectory: URL? = nil, accountStore: HostingAccountStore? = nil, isDisabled: Bool? = nil) {
        let env = ProcessInfo.processInfo.environment
        self.isDisabled = isDisabled ?? (env["APP_STORE"] != nil || env["CAIRN_DISABLE_AVATARS"] == "1")
        let dir = cacheDirectory
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
                .appendingPathComponent("Cairn/avatars", isDirectory: true)
        self.fetcher = AvatarFetcher(cacheDirectory: dir, accountStore: accountStore ?? HostingAccountsModel.shared.store)
    }

    /// Clears cached credentials and negative-cached misses (e.g. after adding a hosting account).
    func invalidateCredentialsAndMissingCache() async {
        cache = cache.filter { _, entry in
            if case .image = entry { return true }
            return false
        }
        cacheOrder = cacheOrder.filter { cache[$0] != nil }
        await fetcher.clearCredentialCache()
    }

    /// Synchronous in-memory lookup so already-loaded avatars render on the first frame without flicker.
    func cachedImage(for email: String) -> NSImage? {
        let key = AvatarResolver.normalizeEmail(email)
        guard AppSettings.shared.value.showsAvatars, !key.isEmpty, case .image(let image) = cache[key] else { return nil }
        promoteLRU(key)
        return image
    }

    /// Forces a fresh avatar download for `email`, clearing both memory and disk cache
    /// (mirrors SourceGit `AvatarManager.Request(email, forceRefetch: true)`).
    func forceRefetch(
        for email: String,
        hostingContext: GitHostingContext? = nil,
        repoDirectory: URL? = nil
    ) async -> NSImage? {
        let key = AvatarResolver.normalizeEmail(email)
        guard !key.isEmpty else { return nil }
        cache.removeValue(forKey: key)
        cacheOrder.removeAll { $0 == key }
        await fetcher.removeCachedFile(forNormalizedEmail: key)
        return await loadImage(for: email, hostingContext: hostingContext, repoDirectory: repoDirectory)
    }

    /// Returns the avatar image for `email`, loading from disk cache, Gravatar/GitHub,
    /// or the repository's Git hosting service (Azure DevOps, GitLab, GitHub, Codeberg, Gitea, Gitee).
    func loadImage(
        for email: String,
        hostingContext: GitHostingContext? = nil,
        repoDirectory: URL? = nil
    ) async -> NSImage? {
        let key = AvatarResolver.normalizeEmail(email)
        guard AppSettings.shared.value.showsAvatars, !key.isEmpty else { return nil }

        let contextKey = hostingContext?.cacheKey ?? ""

        if let entry = cache[key] {
            switch entry {
            case .image(let image):
                promoteLRU(key)
                return image
            case .missing(let checkedContexts):
                if checkedContexts.contains(contextKey) {
                    return nil
                }
            }
        }

        guard !isDisabled else { return nil }

        let flightKey = "\(key)|\(contextKey)"
        let entry: InFlightEntry
        if let existing = inFlight[flightKey] {
            entry = existing
        } else {
            let fetcher = self.fetcher
            let created = InFlightEntry(
                id: UUID(),
                task: Task {
                    await fetcher.fetchAvatar(
                        forNormalizedEmail: key,
                        hostingContext: hostingContext,
                        repoDirectory: repoDirectory
                    )
                }
            )
            inFlight[flightKey] = created
            entry = created
        }

        let cgImage = await entry.task.value
        if inFlight[flightKey]?.id == entry.id {
            inFlight[flightKey] = nil
        }

        if let cgImage {
            let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
            store(.image(image), forKey: key)
            return image
        } else {
            var checked: Set<String> = [contextKey]
            if case .missing(let existing) = cache[key] {
                checked.formUnion(existing)
            }
            store(.missing(checkedContexts: checked), forKey: key)
            return nil
        }
    }

    private func promoteLRU(_ key: String) {
        if let idx = cacheOrder.firstIndex(of: key) {
            cacheOrder.remove(at: idx)
            cacheOrder.append(key)
        }
    }

    private func store(_ entry: Entry, forKey key: String) {
        if let idx = cacheOrder.firstIndex(of: key) {
            cacheOrder.remove(at: idx)
        }
        cacheOrder.append(key)
        cache[key] = entry
        if cacheOrder.count > maxMemoryEntries {
            let evicted = cacheOrder.removeFirst()
            cache.removeValue(forKey: evicted)
        }
    }
}

/// Off-main-actor disk cache, credential lookup, and HTTP loader for avatar images.
private actor AvatarFetcher {
    private static let maxPixelSize = 128

    private enum CredentialCacheEntry {
        case some(GitCredentialValue)
        case absent
    }

    private let cacheDirectory: URL?
    private let accountStore: HostingAccountStore
    private let session: URLSession
    private var credentialCache: [String: CredentialCacheEntry] = [:]

    init(cacheDirectory: URL?, accountStore: HostingAccountStore) {
        self.cacheDirectory = cacheDirectory
        self.accountStore = accountStore
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 5
        config.timeoutIntervalForResource = 10
        config.httpMaximumConnectionsPerHost = 4
        config.urlCache = nil
        self.session = URLSession(configuration: config)
    }

    func clearCredentialCache() {
        credentialCache.removeAll()
    }

    func removeCachedFile(forNormalizedEmail email: String) {
        guard let filename = AvatarResolver.cacheFilename(for: email),
              let fileURL = cacheDirectory?.appendingPathComponent(filename) else {
            return
        }
        try? FileManager.default.removeItem(at: fileURL)
    }

    func fetchAvatar(
        forNormalizedEmail email: String,
        hostingContext: GitHostingContext?,
        repoDirectory: URL?
    ) async -> CGImage? {
        guard let filename = AvatarResolver.cacheFilename(for: email) else { return nil }
        let fileURL = cacheDirectory?.appendingPathComponent(filename)

        // 1. Disk cache
        if let fileURL, let data = try? Data(contentsOf: fileURL) {
            if let image = Self.decodeThumbnail(from: data) {
                return image
            }
            try? FileManager.default.removeItem(at: fileURL)
        }

        // 2. Direct email URL (GitHub noreply or Gravatar with d=404)
        if let directURL = AvatarResolver.avatarURL(for: email, size: Self.maxPixelSize),
           let image = await downloadAndCache(from: directURL, headers: [:], to: fileURL) {
            return image
        }

        // 3. Hosting provider API lookup (Azure DevOps, GitLab, GitHub, Codeberg, Gitea/Forgejo, Gitee)
        if let hostingContext,
           let image = await fetchFromProvider(
               email: email,
               context: hostingContext,
               repoDirectory: repoDirectory,
               cacheFile: fileURL
           ) {
            return image
        }

        // 4. Libravatar universal fallback (d=404)
        if let libravatarURL = AvatarResolver.libravatarURL(for: email, size: Self.maxPixelSize),
           let image = await downloadAndCache(from: libravatarURL, headers: [:], to: fileURL) {
            return image
        }

        return nil
    }

    // MARK: - Provider Lookups

    private func fetchFromProvider(
        email: String,
        context: GitHostingContext,
        repoDirectory: URL?,
        cacheFile: URL?
    ) async -> CGImage? {
        guard let lookupURL = AvatarResolver.providerLookupURL(
            for: email,
            context: context,
            size: Self.maxPixelSize
        ) else {
            return nil
        }

        switch context.provider {
        case .azureDevOps:
            return await fetchAzureDevOpsAvatar(
                email: email,
                lookupURL: lookupURL,
                context: context,
                repoDirectory: repoDirectory,
                cacheFile: cacheFile
            )
        case .gitlab:
            return await fetchGitLabAvatar(
                lookupURL: lookupURL,
                context: context,
                repoDirectory: repoDirectory,
                cacheFile: cacheFile
            )
        case .github:
            return await fetchGitHubAvatar(
                email: email,
                lookupURL: lookupURL,
                context: context,
                repoDirectory: repoDirectory,
                cacheFile: cacheFile
            )
        case .codeberg, .gitea:
            return await fetchGiteaAvatar(
                lookupURL: lookupURL,
                context: context,
                repoDirectory: repoDirectory,
                cacheFile: cacheFile
            )
        case .gitee:
            return await fetchGiteeAvatar(lookupURL: lookupURL, cacheFile: cacheFile)
        case .bitbucket, .sourcehut, .awsCodeCommit:
            return nil
        }
    }

    private func fetchAzureDevOpsAvatar(
        email: String,
        lookupURL: URL,
        context: GitHostingContext,
        repoDirectory: URL?,
        cacheFile: URL?
    ) async -> CGImage? {
        guard let cred = await credential(for: context, repoDirectory: repoDirectory) else {
            return nil
        }
        let headers = [
            "Authorization": cred.basicAuthHeader,
            "Accept": "application/json",
        ]
        struct IdentityResponse: Decodable {
            struct Identity: Decodable {
                let id: String?
                let subjectDescriptor: String?
            }
            let value: [Identity]?
        }

        // 1. Try Azure DevOps Identities API
        if let data = await fetchJSONData(from: lookupURL, headers: headers),
           let decoded = try? JSONDecoder().decode(IdentityResponse.self, from: data),
           let first = decoded.value?.first {
            let imageHeaders = ["Authorization": cred.basicAuthHeader]
            if let descriptor = first.subjectDescriptor,
               let url = AvatarResolver.azureDevOpsAvatarURL(subjectDescriptor: descriptor, context: context),
               let image = await downloadAndCache(from: url, headers: imageHeaders, to: cacheFile) {
                return image
            }
            if let id = first.id,
               let url = AvatarResolver.azureDevOpsIdentityImageURL(identityID: id, context: context),
               let image = await downloadAndCache(from: url, headers: imageHeaders, to: cacheFile) {
                return image
            }
        }

        // 2. Fallback: Git Commits API (`includeUserImageUrl=true`) resolves alias emails too
        if let commitsURL = AvatarResolver.azureDevOpsCommitsURL(email: email, context: context),
           let data = await fetchJSONData(from: commitsURL, headers: headers) {
            struct CommitsResponse: Decodable {
                struct CommitItem: Decodable {
                    struct Author: Decodable { let imageUrl: String? }
                    let author: Author?
                }
                let value: [CommitItem]?
            }
            if let decoded = try? JSONDecoder().decode(CommitsResponse.self, from: data),
               let imageUrlStr = decoded.value?.first?.author?.imageUrl,
               let imageUrl = URL(string: imageUrlStr),
               let image = await downloadAndCache(from: imageUrl, headers: Self.isAzureHost(imageUrl) ? ["Authorization": cred.basicAuthHeader] : [:], to: cacheFile) {
                return image
            }
        }

        return nil
    }

    private func fetchGitLabAvatar(
        lookupURL: URL,
        context: GitHostingContext,
        repoDirectory: URL?,
        cacheFile: URL?
    ) async -> CGImage? {
        var headers = ["Accept": "application/json"]
        if context.webHost != "gitlab.com",
           let cred = await credential(for: context, repoDirectory: repoDirectory) {
            headers["PRIVATE-TOKEN"] = cred.password
        }
        guard let data = await fetchJSONData(from: lookupURL, headers: headers) else { return nil }

        struct GitLabAvatarResponse: Decodable {
            let avatar_url: String?
        }

        guard let decoded = try? JSONDecoder().decode(GitLabAvatarResponse.self, from: data),
              let urlString = decoded.avatar_url,
              let avatarURL = URL(string: urlString) else {
            return nil
        }
        // Skip generic Gravatar identicons/mystery-person URLs that GitLab synthesizes when a user has no avatar.
        if avatarURL.host?.contains("gravatar.com") == true,
           avatarURL.query?.contains("d=identicon") == true || avatarURL.query?.contains("d=mp") == true {
            return nil
        }
        return await downloadAndCache(from: avatarURL, headers: [:], to: cacheFile)
    }

    private func fetchGitHubAvatar(
        email: String,
        lookupURL: URL,
        context: GitHostingContext,
        repoDirectory: URL?,
        cacheFile: URL?
    ) async -> CGImage? {
        var headers = ["Accept": "application/vnd.github+json"]
        if let cred = await credential(for: context, repoDirectory: repoDirectory) {
            headers["Authorization"] = "Bearer \(cred.password)"
        }
        struct User: Decodable {
            let avatar_url: String?
        }

        // 1. The repository's own commits, which also know private emails
        struct CommitItem: Decodable {
            let author: User?
        }
        if let commitsURL = AvatarResolver.gitHubCommitsURL(email: email, context: context),
           let data = await fetchJSONData(from: commitsURL, headers: headers),
           let commits = try? JSONDecoder().decode([CommitItem].self, from: data),
           let urlString = commits.first?.author?.avatar_url,
           let avatarURL = Self.withSizeQuery(urlString, size: Self.maxPixelSize),
           let image = await downloadAndCache(from: avatarURL, headers: [:], to: cacheFile) {
            return image
        }

        // 2. Fallback: user search, for commits that are not pushed yet
        guard let data = await fetchJSONData(from: lookupURL, headers: headers) else { return nil }

        struct GitHubSearchResponse: Decodable {
            let items: [User]?
        }

        guard let decoded = try? JSONDecoder().decode(GitHubSearchResponse.self, from: data),
              let urlString = decoded.items?.first?.avatar_url,
              let avatarURL = Self.withSizeQuery(urlString, size: Self.maxPixelSize) else {
            return nil
        }
        return await downloadAndCache(from: avatarURL, headers: [:], to: cacheFile)
    }

    private func fetchGiteaAvatar(
        lookupURL: URL,
        context: GitHostingContext,
        repoDirectory: URL?,
        cacheFile: URL?
    ) async -> CGImage? {
        var headers = ["Accept": "application/json"]
        if context.webHost != "codeberg.org" && context.webHost != "gitea.org",
           let cred = await credential(for: context, repoDirectory: repoDirectory) {
            headers["Authorization"] = "token \(cred.password)"
        }
        guard let data = await fetchJSONData(from: lookupURL, headers: headers) else { return nil }

        struct GiteaSearchResponse: Decodable {
            struct User: Decodable {
                let avatar_url: String?
            }
            let data: [User]?
        }

        guard let decoded = try? JSONDecoder().decode(GiteaSearchResponse.self, from: data),
              let urlString = decoded.data?.first?.avatar_url,
              let avatarURL = URL(string: urlString) else {
            return nil
        }
        return await downloadAndCache(from: avatarURL, headers: [:], to: cacheFile)
    }

    private func fetchGiteeAvatar(lookupURL: URL, cacheFile: URL?) async -> CGImage? {
        guard let data = await fetchJSONData(from: lookupURL, headers: ["Accept": "application/json"]) else {
            return nil
        }

        struct GiteeUser: Decodable {
            let avatar_url: String?
        }

        guard let users = try? JSONDecoder().decode([GiteeUser].self, from: data),
              let urlString = users.first?.avatar_url,
              !urlString.contains("no_portrait"),
              let avatarURL = URL(string: urlString) else {
            return nil
        }
        return await downloadAndCache(from: avatarURL, headers: [:], to: cacheFile)
    }

    // MARK: - Helpers

    private func credential(for context: GitHostingContext, repoDirectory: URL?) async -> GitCredentialValue? {
        // Two repositories of one owner can use different accounts.
        let key = "\(context.cacheKey)|\(repoDirectory?.path ?? "")"
        if let cached = credentialCache[key] {
            switch cached {
            case .some(let value): return value
            case .absent: return nil
            }
        }
        // Prefer an explicit account configured in Cairn Settings > Git (Keychain),
        // then fall back to `git credential fill`.
        var choice: AccountChoice?
        if let repoDirectory, let host = HostingAccount.httpsHost(of: context.webURL.absoluteString) {
            choice = await AccountChoice.load(host: host, in: repoDirectory)
        }
        switch accountStore.match(for: context, choice: choice) {
        case .account(let account):
            if let configured = accountStore.credential(for: account) {
                credentialCache[key] = .some(configured)
                return configured
            }
        case .several:
            // Not the user's answer yet, and git's saved login could be the wrong person too.
            credentialCache[key] = .absent
            return nil
        case .none: break
        }
        let fetched = await GitCredential.fill(for: context.webURL, in: repoDirectory)
        credentialCache[key] = fetched.map(CredentialCacheEntry.some) ?? .absent
        return fetched
    }

    private func fetchJSONData(from url: URL, headers: [String: String]) async -> Data? {
        var request = URLRequest(url: url)
        for (field, value) in headers {
            request.setValue(value, forHTTPHeaderField: field)
        }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  !data.isEmpty else {
                return nil
            }
            return data
        } catch {
            return nil
        }
    }

    private func downloadAndCache(from url: URL, headers: [String: String], to fileURL: URL?) async -> CGImage? {
        var request = URLRequest(url: url)
        for (field, value) in headers {
            request.setValue(value, forHTTPHeaderField: field)
        }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  !data.isEmpty,
                  let image = Self.decodeThumbnail(from: data) else {
                return nil
            }
            if let fileURL, let cacheDirectory {
                try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
                try? data.write(to: fileURL, options: .atomic)
            }
            return image
        } catch {
            return nil
        }
    }

    /// The image address comes from a server reply: the token only goes to Azure itself.
    private static func isAzureHost(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host()?.lowercased() else { return false }
        return host == "dev.azure.com" || host.hasSuffix(".dev.azure.com") || host.hasSuffix(".visualstudio.com")
    }

    private static func withSizeQuery(_ urlString: String, size: Int) -> URL? {
        guard var comps = URLComponents(string: urlString) else { return nil }
        var items = comps.queryItems ?? []
        if !items.contains(where: { $0.name == "s" || $0.name == "size" }) {
            items.append(URLQueryItem(name: "s", value: "\(size)"))
            comps.queryItems = items
        }
        return comps.url
    }

    private static func decodeThumbnail(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
