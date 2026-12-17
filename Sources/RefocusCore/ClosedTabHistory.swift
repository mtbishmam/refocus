import Foundation

public enum ClosedTabHistory {
    public struct Entry: Identifiable, Sendable {
        public let latest: ClosedBrowserTab
        public let site: String
        public var count: Int
        public var id: String { latest.url }

        public func matches(_ search: String) -> Bool {
            search.split(whereSeparator: \.isWhitespace).allSatisfy { word in
                [latest.title, latest.url, latest.browserName, site].contains {
                    $0.localizedCaseInsensitiveContains(String(word))
                }
            }
        }
    }

    public static func entries(from tabs: [ClosedBrowserTab]) -> [Entry] {
        var indexes: [String: Int] = [:]
        var entries: [Entry] = []
        for tab in tabs.sorted(by: { $0.closedAt > $1.closedAt }) {
            if let index = indexes[tab.url] {
                entries[index].count += 1
                continue
            }
            let host = URL(string: tab.url)?.host?.lowercased() ?? "Other"
            let site = BrowserLimitSettings.isYouTubeRule(host) ? "youtube.com"
                : (host.hasPrefix("www.") ? String(host.dropFirst(4)) : host)
            indexes[tab.url] = entries.count
            entries.append(Entry(latest: tab, site: site, count: 1))
        }
        return entries
    }
}
