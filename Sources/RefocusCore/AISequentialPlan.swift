import Foundation

/// Preserve the Responses API's output order; item IDs are opaque, not sortable.
public struct AIResponseToolOrder: Sendable {
    private var items: [(id: String, index: Int)] = []

    public init() {}

    public mutating func record(id: String, outputIndex: Int?) {
        guard !items.contains(where: { $0.id == id }) else { return }
        items.append((id, outputIndex ?? items.count))
    }

    public var orderedIDs: [String] {
        items.enumerated().sorted {
            $0.element.index == $1.element.index
                ? $0.offset < $1.offset : $0.element.index < $1.element.index
        }.map { $0.element.id }
    }
}

/// A single, explicitly requested start followed by consecutive AI-created tasks.
/// Explicit per-task clock times take precedence, so ambiguous prompts are left
/// to the ordinary scheduling path.
public struct AISequentialPlan: Sendable {
    public private(set) var nextMinute: Int
    public private(set) var hasWritten = false
    public private(set) var handledTaskIDs: Set<UUID> = []

    public init?(prompt: String) {
        func match(_ pattern: String, in text: String) -> NSTextCheckingResult? {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .anchorsMatchLines]) else { return nil }
            return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
        }
        guard match(#"\b(?:tasks?|schedule|plan|create|add|assign)\b"#, in: prompt) != nil,
              let anchor = match(#"\b(?:starting|beginning|start|begin)[ \t]+(?:from|at)[ \t]+(\d{1,2})(?::([0-5]\d))?[ \t]*(a\.?m\.?|p\.?m\.?)?(?![\w:])"#, in: prompt),
              let hourRange = Range(anchor.range(at: 1), in: prompt),
              let hour = Int(prompt[hourRange]),
              let fullRange = Range(anchor.range, in: prompt) else { return nil }
        let minute = Range(anchor.range(at: 2), in: prompt).flatMap { Int(prompt[$0]) } ?? 0
        let meridiem = Range(anchor.range(at: 3), in: prompt).map { String(prompt[$0]).lowercased().replacingOccurrences(of: ".", with: "") }
        guard [0, 30].contains(minute) else { return nil }
        let hour24: Int
        if let meridiem {
            guard (1...12).contains(hour) else { return nil }
            hour24 = hour % 12 + (meridiem == "pm" ? 12 : 0)
        } else {
            guard (0...23).contains(hour) else { return nil }
            hour24 = hour
        }
        let remainder = String(prompt[..<fullRange.lowerBound]) + " " + String(prompt[fullRange.upperBound...])
        // Do not reinterpret a list that already gives individual clock times.
        guard match(#"\b\d{1,2}(?::[0-5]\d)?\s*(?:a\.?m\.?|p\.?m\.?)(?!\w)"#, in: remainder) == nil,
              match(#"\b(?:at|from)\s+(?:[01]?\d|2[0-3]):[0-5]\d\b"#, in: remainder) == nil,
              match(#"^\s*(?:[-*•]\s*)?(?:[01]?\d|2[0-3]):[0-5]\d\s*(?:[-–—>]|→|to\b)"#, in: remainder) == nil else { return nil }
        nextMinute = hour24 * 60 + minute
    }

    /// Advance only after the task was durably written and verified.
    public mutating func recordVerifiedTask(id: UUID, endingAt minute: Int) {
        nextMinute = max(nextMinute, minute)
        hasWritten = true
        handledTaskIDs.insert(id)
    }

    /// Find the next half-hour slot without displacing existing work or Rest.
    public func nextAvailableStart(cycles: Int, occupied: [Range<Int>]) -> Int? {
        guard (1...4).contains(cycles) else { return nil }
        let duration = cycles * 30
        var candidate = ((max(0, nextMinute) + 29) / 30) * 30
        while candidate + duration <= 1_440 {
            let overlaps = occupied.filter { $0.lowerBound < candidate + duration && $0.upperBound > candidate }
            guard let end = overlaps.map(\.upperBound).max() else { return candidate }
            candidate = ((end + 29) / 30) * 30
        }
        return nil
    }
}
