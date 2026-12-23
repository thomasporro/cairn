import Foundation

/// Where Cairn lives on the web, and the issue form Report a Bug fills in.
public enum AppInfo {
    /// How finished Cairn is. Goes away at 1.0.
    public static let stage = "Beta"
    public static let repositoryURL = URL(string: "https://github.com/thomasporro/cairn")!
    public static let sourceGitURL = URL(string: "https://github.com/sourcegit-org/sourcegit")!
    public static var releasesURL: URL { repositoryURL.appending(path: "releases") }
    public static var licenseURL: URL { repositoryURL.appending(path: "blob/main/LICENSE") }

    /// The update feed of nightly builds. `tools/release.sh --nightly --publish` writes it.
    public static var nightlyFeedURL: URL { releasesURL.appending(path: "download/nightly/appcast.xml") }

    /// GitHub answers "414 URI Too Long" a little above this.
    static let maxIssueURLLength = 8000

    /// A new issue with the form `.github/ISSUE_TEMPLATE/bug_report.yml` filled in: the query names are
    /// its field ids. Nil when the description does not fit in a link.
    public static func bugReportURL(
        title: String, description: String, version: String, macOS: String, git: String
    ) -> URL? {
        var components = URLComponents(url: repositoryURL.appending(path: "issues/new"), resolvingAgainstBaseURL: false)!
        let fields = [
            "template": "bug_report.yml", "title": title, "description": description,
            "version": version, "macos": macOS, "git": git,
        ]
        // URLComponents leaves "+" alone, and GitHub reads it as a space.
        var allowed = CharacterSet.alphanumerics.intersection(CharacterSet(charactersIn: Unicode.Scalar(0)..<Unicode.Scalar(128)))
        allowed.insert(charactersIn: "-._~")
        components.percentEncodedQueryItems = fields.filter { !$0.value.isEmpty }.sorted { $0.key < $1.key }.map {
            URLQueryItem(name: $0.key, value: $0.value.addingPercentEncoding(withAllowedCharacters: allowed))
        }
        guard let url = components.url, url.absoluteString.utf8.count <= maxIssueURLLength else { return nil }
        return url
    }
}
