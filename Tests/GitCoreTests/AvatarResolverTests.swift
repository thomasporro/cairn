import Foundation
import GitCore
import Testing

@Suite("AvatarResolver")
struct AvatarResolverTests {
    @Test("Normalizes email and computes lowercase MD5")
    func md5Hash() {
        // Known Gravatar test vector: MD5("myemailaddress@example.com")
        #expect(AvatarResolver.normalizeEmail("  MyEmailAddress@example.com \n") == "myemailaddress@example.com")
        #expect(AvatarResolver.emailMD5("  MyEmailAddress@example.com ") == "0bc83cb571cd1c50ba6f3e8a78ef1346")
    }

    @Test("Resolves standard email to Gravatar with d=404")
    func gravatarURL() {
        let url = AvatarResolver.avatarURL(for: "MyEmailAddress@example.com", size: 128)
        #expect(url?.absoluteString == "https://www.gravatar.com/avatar/0bc83cb571cd1c50ba6f3e8a78ef1346?s=128&d=404")
    }

    @Test("Resolves GitHub noreply email with numeric user ID")
    func githubNoreplyWithID() {
        let url = AvatarResolver.avatarURL(for: "12345+octocat@users.noreply.github.com", size: 128)
        #expect(url?.absoluteString == "https://avatars.githubusercontent.com/u/12345?s=128")
    }

    @Test("Resolves GitHub bot noreply email with numeric user ID")
    func githubBotWithID() {
        let url = AvatarResolver.avatarURL(for: "49699333+dependabot[bot]@users.noreply.github.com", size: 64)
        #expect(url?.absoluteString == "https://avatars.githubusercontent.com/u/49699333?s=64")
    }

    @Test("Resolves GitHub noreply email without numeric user ID")
    func githubNoreplyUsername() {
        let url = AvatarResolver.avatarURL(for: "OctoCat@users.noreply.github.com", size: 128)
        #expect(url?.absoluteString == "https://avatars.githubusercontent.com/octocat?s=128")
    }

    @Test("Strips [bot] suffix for GitHub noreply username without ID")
    func githubBotUsername() {
        let url = AvatarResolver.avatarURL(for: "dependabot[bot]@users.noreply.github.com", size: 128)
        #expect(url?.absoluteString == "https://avatars.githubusercontent.com/dependabot?s=128")
    }

    @Test("Rejects empty or invalid emails")
    func invalidEmails() {
        #expect(AvatarResolver.avatarURL(for: "") == nil)
        #expect(AvatarResolver.avatarURL(for: "   ") == nil)
        #expect(AvatarResolver.avatarURL(for: "not-an-email") == nil)
        #expect(AvatarResolver.cacheFilename(for: "  ") == nil)
    }

    @Test("A lookup goes to the port of the remote, where the account's token belongs", arguments: ["gitlab.company.com", "github.company.com"])
    func lookupKeepsThePort(host: String) throws {
        let context = try #require(GitHostingService.hostingContext(for: "https://\(host):8443/team/app.git"))
        let url = try #require(AvatarResolver.providerLookupURL(for: "a@company.com", context: context))
        #expect(url.host() == host && url.port == 8443)
        let standard = try #require(GitHostingService.hostingContext(for: "https://\(host)/team/app.git"))
        #expect(AvatarResolver.providerLookupURL(for: "a@company.com", context: standard)?.port == nil)
        #expect(context.cacheKey != standard.cacheKey)
    }
}
