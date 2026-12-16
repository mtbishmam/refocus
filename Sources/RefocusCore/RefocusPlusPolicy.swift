import Foundation

public enum RefocusPlusPolicy {
    public static let sessionDuration: TimeInterval = 6 * 60 * 60
    public static let stremioBundleID = "com.westbridge.stremio5-mac"
    public static let discordBundleID = "com.hnc.Discord"
    public static let curfewEndHour = 8
    public static let curfewStartHour = 2

    public enum AppRestriction: Equatable, Sendable {
        case entertainmentLimit
        case nightCurfew

        public var bundleIDs: [String] {
            switch self {
            case .entertainmentLimit: [RefocusPlusPolicy.stremioBundleID]
            case .nightCurfew: [RefocusPlusPolicy.stremioBundleID, RefocusPlusPolicy.discordBundleID]
            }
        }
    }

    public enum Phase: Equatable, Sendable {
        case ready
        case entertainment(until: Date)
        case finished(until: Date)
        case curfew(until: Date)

        public var appRestriction: (kind: AppRestriction, deadline: Date)? {
            switch self {
            case .ready, .entertainment: nil
            case .finished(let until): (.entertainmentLimit, until)
            case .curfew(let until): (.nightCurfew, until)
            }
        }
    }

    public static func phase(at now: Date, startedAt: Date?) -> Phase {
        let calendar = WallClock.dhakaCalendar()
        let today = calendar.startOfDay(for: now)
        let morning = boundary(hour: curfewEndHour, after: today, calendar: calendar)
        let earlyCurfew = boundary(hour: curfewStartHour, after: today, calendar: calendar)
        if now >= earlyCurfew && now < morning { return .curfew(until: morning) }

        let entertainmentDay = now >= morning ? today : calendar.date(byAdding: .day, value: -1, to: today)!
        let startOfDay = boundary(hour: curfewEndHour, after: entertainmentDay, calendar: calendar)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: entertainmentDay)!
        let curfew = boundary(hour: curfewStartHour, after: tomorrow, calendar: calendar)
        let reset = boundary(hour: curfewEndHour, after: tomorrow, calendar: calendar)
        guard let startedAt, startedAt >= startOfDay, startedAt < curfew else { return .ready }
        let end = min(startedAt.addingTimeInterval(sessionDuration), curfew)
        return now < end ? .entertainment(until: end) : .finished(until: reset)
    }

    /// A maximum scope for an already-requested quit, not a trigger. The
    /// sandboxed caller decides whether a session has actually expired.
    /// A helper launched just before reset cannot act during the morning:
    /// a new six-hour session cannot expire until six hours after the reset.
    public static func helperQuitScope(at now: Date) -> AppRestriction? {
        let calendar = WallClock.dhakaCalendar()
        let today = calendar.startOfDay(for: now)
        let reset = boundary(hour: curfewEndHour, after: today, calendar: calendar)
        if now < boundary(hour: curfewStartHour, after: today, calendar: calendar) { return .entertainmentLimit }
        if now < reset { return .nightCurfew }
        return now < reset.addingTimeInterval(sessionDuration) ? nil : .entertainmentLimit
    }

    private static func boundary(hour: Int, after start: Date, calendar: Calendar) -> Date {
        calendar.date(bySettingHour: hour, minute: 0, second: 0, of: start)!
    }
}
