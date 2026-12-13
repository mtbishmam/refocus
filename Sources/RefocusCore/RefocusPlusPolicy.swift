import Foundation

public enum RefocusPlusPolicy {
    public static let sessionDuration: TimeInterval = 6 * 60 * 60
    public static let stremioBundleID = "com.westbridge.stremio5-mac"

    public enum Phase: Equatable, Sendable {
        case ready
        case entertainment(until: Date)
        case finished(until: Date)
        case curfew(until: Date)
    }

    public static func phase(at now: Date, startedAt: Date?) -> Phase {
        let calendar = WallClock.dhakaCalendar()
        let today = calendar.startOfDay(for: now)
        let morning = boundary(hour: 6, after: today, calendar: calendar)
        let earlyCurfew = boundary(hour: 2, after: today, calendar: calendar)
        if now >= earlyCurfew && now < morning { return .curfew(until: morning) }

        let entertainmentDay = now >= morning ? today : calendar.date(byAdding: .day, value: -1, to: today)!
        let startOfDay = boundary(hour: 6, after: entertainmentDay, calendar: calendar)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: entertainmentDay)!
        let curfew = boundary(hour: 2, after: tomorrow, calendar: calendar)
        let reset = boundary(hour: 6, after: tomorrow, calendar: calendar)
        guard let startedAt, startedAt >= startOfDay, startedAt < curfew else { return .ready }
        let end = min(startedAt.addingTimeInterval(sessionDuration), curfew)
        return now < end ? .entertainment(until: end) : .finished(until: reset)
    }

    public static func isCurfew(at now: Date) -> Bool {
        if case .curfew = phase(at: now, startedAt: nil) { return true }
        return false
    }

    private static func boundary(hour: Int, after start: Date, calendar: Calendar) -> Date {
        calendar.date(bySettingHour: hour, minute: 0, second: 0, of: start)!
    }
}
