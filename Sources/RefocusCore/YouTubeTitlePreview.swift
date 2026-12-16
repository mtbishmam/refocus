import Foundation

public enum YouTubeTitlePreview {
    private static let videoPages = BrowserLimitSettings(trackedDomains: [
        "youtube.com/watch", "youtube.com/shorts", "youtube.com/live",
    ])

    public static func videoTitle(url: String, title: String) -> String? {
        guard videoPages.trackedRule(for: url) != nil else { return nil }
        return normalizedTitle(title)
    }

    public static func normalizedTitle(_ raw: String) -> String? {
        var title = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if title.hasSuffix(" - YouTube") { title.removeLast(" - YouTube".count) }
        let bounded = String(title.unicodeScalars.prefix(256))
        return bounded.isEmpty || bounded.caseInsensitiveCompare("YouTube") == .orderedSame ? nil : bounded
    }

    public enum Verdict: String, Sendable {
        case productive, distracting, unsure
    }

    public struct Result: Sendable {
        public let verdict: Verdict
        public let usage: AITokenUsage?
    }

    public static func decodeResponse(_ data: Data) throws -> Result {
        let value = try JSONDecoder().decode(Response.self, from: data)
        let content = (value.output ?? []).filter { $0.type == "message" }.flatMap { $0.content ?? [] }
        let label = content.count == 1 && content[0].type == "output_text"
            ? content[0].text?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "" : ""
        let verdict = value.status == "completed" ? Verdict(rawValue: label) ?? .unsure : .unsure
        return Result(verdict: verdict, usage: value.usage.map {
            AITokenUsage(inputTokens: $0.input_tokens, outputTokens: $0.output_tokens,
                         totalTokens: $0.total_tokens, cachedInputTokens: $0.input_tokens_details?.cached_tokens ?? 0)
        })
    }

    private struct Response: Decodable {
        struct Item: Decodable {
            struct Content: Decodable {
                let type: String
                let text: String?
            }
            let type: String
            let content: [Content]?
        }
        struct Usage: Decodable {
            struct Details: Decodable { let cached_tokens: Int? }
            let input_tokens: Int
            let output_tokens: Int
            let total_tokens: Int
            let input_tokens_details: Details?
        }
        let status: String
        let output: [Item]?
        let usage: Usage?
    }
}
