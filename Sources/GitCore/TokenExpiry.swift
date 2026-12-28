import Foundation

/// When an access token ends. Only advice: the host decides, so Cairn still tries the token after the date.
extension HostingAccount {
    /// `expires` of a token the user marked as "Never expires".
    public static let neverExpires = "never"

    private static var dayStyle: Date.ISO8601FormatStyle { .init(timeZone: .current).year().month().day() }

    /// `date` as it is kept in `expires`.
    public static func day(of date: Date) -> String { date.formatted(dayStyle) }

    /// nil without a date, and for a value this version does not know.
    public var expiryDate: Date? { expires.flatMap { try? Date($0, strategy: Self.dayStyle) } }

    /// Negative once the date has passed.
    public func daysToExpiry(now: Date = .now) -> Int? {
        guard let expiryDate else { return nil }
        let calendar = Calendar.current
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: expiryDate)).day
    }

    /// From 7 days before the date.
    public func expiresSoon(now: Date = .now) -> Bool { daysToExpiry(now: now).map { $0 <= 7 } ?? false }

    /// After a command that worked: once a day, and not after the date, which must then be wrong.
    /// `lastWarned` is the day of the last warning.
    public func shouldWarnExpiry(lastWarned: String?, now: Date = .now) -> Bool {
        guard let days = daysToExpiry(now: now), days >= 0 else { return false }
        return expiresSoon(now: now) && lastWarned != Self.day(of: now)
    }

    /// For the account list. nil while there is nothing to say.
    public func expiryText(now: Date = .now) -> String? {
        if expires == Self.neverExpires { return "Never expires" }
        guard expiresSoon(now: now), let days = daysToExpiry(now: now) else { return nil }
        return switch days {
        case ..<0: "Expired"
        case 0: "Expires today"
        case 1: "Expires tomorrow"
        default: "Expires in \(days) days"
        }
    }

    /// Whether the host tells the end of a token when it is tested.
    public static func tellsExpiry(_ provider: GitHostingProvider) -> Bool { provider == .github || provider == .gitlab }

    /// The day in GitHub's `github-authentication-token-expiration` header: `2027-03-01 09:10:31 UTC` or `… +0100`.
    static func day(fromGitHubHeader value: String) -> String? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        return format.date(from: value).map(day(of:))
    }

    /// The day in GitLab's answer about a token. nil also for a token without an end.
    static func day(fromGitLab data: Data) -> String? {
        struct Token: Decodable { let expires_at: String? }
        return try? JSONDecoder().decode(Token.self, from: data).expires_at
    }
}
