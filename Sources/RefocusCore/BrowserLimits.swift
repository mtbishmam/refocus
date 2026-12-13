import Foundation

public struct BrowserLimitSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var minutesPerRollingHour: Int
    public var trackedDomains: [String]

    public init(
        enabled: Bool = false,
        minutesPerRollingHour: Int = 5,
        trackedDomains: [String] = ["facebook.com", "instagram.com", "youtube.com/shorts"]
    ) {
        self.enabled = enabled
        self.minutesPerRollingHour = min(60, max(1, minutesPerRollingHour))
        self.trackedDomains = Self.normalizedDomains(trackedDomains)
    }

    public static let `default` = BrowserLimitSettings()

    public var limitSeconds: Int { minutesPerRollingHour * 60 }

    public static func normalizedDomains(_ domains: [String]) -> [String] {
        var seen: Set<String> = []
        return domains.compactMap { raw in
            let input = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !input.isEmpty else { return nil }
            let urlText = input.contains("://") ? input : "https://\(input)"
            guard let components = URLComponents(string: urlText),
                  var host = components.host?.lowercased(), !host.isEmpty else { return nil }
            host = host.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            if host.hasPrefix("www.") { host.removeFirst(4) }
            guard host.contains("."),
                  host.range(of: #"^[a-z0-9.-]+$"#, options: .regularExpression) != nil else { return nil }

            var path = components.percentEncodedPath.lowercased()
            while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
            guard !path.contains(where: \.isWhitespace),
                  path.range(of: #"^/[a-z0-9._~!$&'()*+,;=:@%/-]*$"#, options: .regularExpression) != nil || path.isEmpty || path == "/" else {
                return nil
            }
            if path == "/" { path = "" }
            let rule = host + path
            guard !seen.contains(rule) else { return nil }
            seen.insert(rule)
            return rule
        }
    }

    public func trackedDomain(for host: String) -> String? {
        let cleanHost = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return trackedDomains.first { rule in
            let ruleHost = String(rule.prefix { $0 != "/" })
            let hasNoPath = ruleHost.count == rule.count
            return hasNoPath && (cleanHost == ruleHost || cleanHost.hasSuffix("." + ruleHost))
        }
    }

    public func trackedRule(for rawURL: String) -> String? {
        guard let components = URLComponents(string: rawURL),
              var host = components.host?.lowercased(), !host.isEmpty else { return nil }
        host = host.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if host.hasPrefix("www.") { host.removeFirst(4) }
        var path = components.percentEncodedPath.lowercased()
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        if path == "/" { path = "" }

        return trackedDomains.first { rule in
            let slash = rule.firstIndex(of: "/")
            let ruleHost = slash.map { String(rule[..<$0]) } ?? rule
            let rulePath = slash.map { String(rule[$0...]) } ?? ""
            let hostMatches = host == ruleHost || host.hasSuffix("." + ruleHost)
            guard hostMatches else { return false }
            guard !rulePath.isEmpty else { return true }
            return path == rulePath || path.hasPrefix(rulePath + "/")
        }
    }
}

public struct BrowserUsageSession: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var host: String
    public var browserBundleID: String
    public var browserName: String
    public var startedAt: Date
    public var lastSeenAt: Date
    public var endedAt: Date?

    public init(
        id: UUID = UUID(), host: String, browserBundleID: String,
        browserName: String, startedAt: Date, lastSeenAt: Date,
        endedAt: Date? = nil
    ) {
        self.id = id
        self.host = host
        self.browserBundleID = browserBundleID
        self.browserName = browserName
        self.startedAt = startedAt
        self.lastSeenAt = lastSeenAt
        self.endedAt = endedAt
    }
}

public struct ClosedBrowserTab: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var url: String
    public var title: String
    public var browserBundleID: String
    public var browserName: String
    public var closedAt: Date

    public init(
        id: UUID = UUID(), url: String, title: String,
        browserBundleID: String, browserName: String, closedAt: Date
    ) {
        self.id = id
        self.url = url
        self.title = title
        self.browserBundleID = browserBundleID
        self.browserName = browserName
        self.closedAt = closedAt
    }
}

public enum BrowserUsagePolicy {
    /// When exhausted, find when at least one second of budget returns,
    /// assuming browsing stops now. Use the same rounding as enforcement.
    public static func nextAvailableAt(
        in sessions: [BrowserUsageSession], windowSeconds: TimeInterval, now: Date,
        limitSeconds: Int, usedSeconds: Int, activeSessionID: UUID? = nil
    ) -> Date? {
        guard usedSeconds >= limitSeconds, limitSeconds > 0, windowSeconds > 0 else { return nil }
        let stopped = sessions.map { session in
            var copy = session
            if copy.id == activeSessionID { copy.endedAt = now }
            return copy
        }
        var low = 1
        var high = Int(windowSeconds.rounded(.up))
        while low < high {
            let middle = (low + high) / 2
            let future = now.addingTimeInterval(Double(middle))
            let used = seconds(in: stopped, since: future.addingTimeInterval(-windowSeconds), through: future)
            if used < limitSeconds { high = middle } else { low = middle + 1 }
        }
        return now.addingTimeInterval(Double(low))
    }

    public static func remainingSeconds(
        limitSeconds: Int,
        reportedUsageSeconds: Int,
        trackingActive: Bool,
        sampledAt: Date,
        now: Date
    ) -> Int {
        let liveSeconds = trackingActive
            ? max(0, Int(now.timeIntervalSince(sampledAt)))
            : 0
        return max(0, limitSeconds - max(0, reportedUsageSeconds) - liveSeconds)
    }

    public static func seconds(
        in sessions: [BrowserUsageSession],
        since windowStart: Date,
        through now: Date,
        activeSessionID: UUID? = nil
    ) -> Int {
        guard now > windowStart else { return 0 }
        let total = sessions.reduce(TimeInterval.zero) { result, session in
            let effectiveEnd: Date
            if session.id == activeSessionID {
                effectiveEnd = now
            } else {
                effectiveEnd = session.endedAt ?? session.lastSeenAt
            }
            let start = max(session.startedAt, windowStart)
            let end = min(effectiveEnd, now)
            return result + max(0, end.timeIntervalSince(start))
        }
        return Int(total.rounded(.down))
    }
}
