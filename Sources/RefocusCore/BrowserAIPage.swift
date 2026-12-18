import Foundation

/// The exact fields permitted in the automatic classifier request. Keep
/// opaque paths, queries, and identifying URL parameters out of the payload.
public struct BrowserAIPage: Codable, Hashable, Sendable {
    public let url: String
    public let title: String

    private static let routeHints: Set<String> = [
        "watch", "shorts", "live", "reels", "reel", "feed", "videos", "news",
        "docs", "documentation", "tutorial", "learn", "course", "reference", "wiki",
        "anime", "manga", "games", "entertainment",
    ]
    private static let sensitiveRoutes: Set<String> = [
        "login", "signin", "sign-in", "auth", "oauth", "sso", "password",
        "reset", "account", "checkout", "payment", "inbox", "messages",
    ]

    public init?(url: String, title: String) {
        guard let source = URLComponents(string: url),
              let scheme = source.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = source.host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")),
              host.utf8.count <= 253, host.contains("."), !host.contains(":"),
              !host.allSatisfy({ $0.isNumber || $0 == "." }),
              ![".local", ".localhost", ".lan", ".internal", ".home.arpa", ".test"].contains(where: host.hasSuffix),
              source.user == nil, source.password == nil,
              let title = YouTubeTitlePreview.normalizedTitle(title) else { return nil }
        let path = source.path.lowercased().split(separator: "/").map(String.init)
        guard !path.contains(where: Self.sensitiveRoutes.contains) else { return nil }
        var sanitized = URLComponents()
        sanitized.scheme = scheme
        sanitized.host = host
        if let first = path.first, Self.routeHints.contains(first) { sanitized.path = "/" + first }
        guard let address = sanitized.string else { return nil }
        self.url = address
        self.title = title
    }

    public static let dwell: TimeInterval = 4
    public static let requestSpacing: TimeInterval = 10
    public static let retryDelay: TimeInterval = 60
    public static let maximumRoutingWait: TimeInterval = 30
}
