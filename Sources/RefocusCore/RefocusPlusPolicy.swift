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

    public enum WebsiteMode: Equatable, Sendable {
        case untracked, checking, ask, entertainment, blocked
        case hourly(String), hourlyWithOffer(String)

        public var hourlyDomain: String? {
            switch self {
            case .hourly(let domain), .hourlyWithOffer(let domain): domain
            default: nil
            }
        }

        public var offersEntertainment: Bool {
            switch self {
            case .ask, .hourlyWithOffer: true
            default: false
            }
        }
    }

    public enum WebsiteClassification: Equatable, Sendable {
        case off, pending, productive, distracting, unsure

        public init(_ verdict: YouTubeTitlePreview.Verdict) {
            switch verdict {
            case .productive: self = .productive
            case .distracting: self = .distracting
            case .unsure: self = .unsure
            }
        }
    }

    public static func websiteMode(
        phase: Phase, entertainmentRule: String?, hourlyRule: String?, deferred: Bool,
        classification: WebsiteClassification = .off, host: String? = nil, entertainmentEnabled: Bool = true
    ) -> WebsiteMode {
        let entertainmentRule = entertainmentEnabled ? entertainmentRule : nil
        let hourly = hourlyRule.map(WebsiteMode.hourly) ?? .untracked
        // Keep the explicit curfew and lockout for configured entertainment
        // sites. AI-only sites can still use hourly time when no offer is possible.
        if entertainmentRule != nil {
            switch phase {
            case .finished, .curfew: return .blocked
            case .ready, .entertainment: break
            }
        }
        if classification != .off {
            let fallback = (hourlyRule ?? entertainmentRule).map(WebsiteMode.hourly) ?? .untracked
            switch classification {
            case .off: break
            case .pending:
                // Don't charge or close a productive video while waiting for
                // its verdict. The caller bounds this wait.
                return .checking
            case .productive: return .untracked
            case .unsure: return fallback
            case .distracting:
                guard let domain = hourlyRule ?? entertainmentRule ?? host else { return hourly }
                guard entertainmentEnabled else { return .hourly(domain) }
                switch phase {
                case .ready: return deferred ? .hourly(domain) : .hourlyWithOffer(domain)
                case .entertainment: return .entertainment
                case .finished, .curfew: return .hourly(domain)
                }
            }
        }
        guard let entertainmentRule else {
            return hourly
        }
        switch phase {
        case .ready: return deferred ? .hourly(hourlyRule ?? entertainmentRule) : .ask
        case .entertainment: return .entertainment
        case .finished, .curfew: return .blocked
        }
    }

    public struct EntertainmentOffer: Equatable, Sendable {
        public let id: UUID
        public let site: String
        public let deadline: Date
        public let supportsHourly: Bool
        public let title: String?
    }

    public struct EntertainmentPrompt: Sendable {
        public static let decisionSeconds: TimeInterval = 15
        public private(set) var offer: EntertainmentOffer?
        private var key: String?
        private var deferredKeys: Set<String> = []
        private var hourEnd = Date.distantPast

        public init() {}

        public mutating func isDeferred(_ key: String, at now: Date) -> Bool {
            updateHour(at: now)
            if let offer, now >= offer.deadline { deferCurrent(at: now) }
            return deferredKeys.contains(key)
        }

        public mutating func request(key: String, site: String, supportsHourly: Bool, title: String? = nil, at now: Date) {
            updateHour(at: now)
            guard offer == nil, !deferredKeys.contains(key) else { return }
            self.key = key
            offer = EntertainmentOffer(id: UUID(), site: site,
                deadline: min(now.addingTimeInterval(Self.decisionSeconds), hourEnd),
                supportsHourly: supportsHourly, title: title)
        }

        public mutating func respond(id: UUID, at now: Date) -> Bool {
            guard let offer, offer.id == id, now < offer.deadline else { return false }
            deferCurrent(at: now)
            return true
        }

        public mutating func deferCurrent(at now: Date) {
            updateHour(at: now)
            if let key { deferredKeys.insert(key) }
            clearOffer()
        }

        public mutating func clearOffer() {
            offer = nil
            key = nil
        }

        private mutating func updateHour(at now: Date) {
            let end = BrowserUsagePolicy.hour(containing: now).end
            if end != hourEnd {
                hourEnd = end
                deferredKeys.removeAll(keepingCapacity: true)
                clearOffer()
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
