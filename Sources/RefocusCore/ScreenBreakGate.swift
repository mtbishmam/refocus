import Foundation

public struct ScreenBreakGate {
    public let cycleStart: Date
    public let scheduledEnd: Date
    public private(set) var dismissAt: Date?

    public init(cycleStart: Date, scheduledEnd: Date) {
        self.cycleStart = cycleStart
        self.scheduledEnd = scheduledEnd
    }

    public mutating func answer(_ text: String, at date: Date) -> Bool {
        guard dismissAt == nil, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        dismissAt = date < scheduledEnd ? scheduledEnd : date.addingTimeInterval(30)
        return true
    }
}
