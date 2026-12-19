import Foundation

struct UsageCycle: Codable, Equatable {
    enum Phase: String, Codable {
        case available
        case operaOnly
        case cooldown
    }

    enum Limit: String {
        case social
        case opera

        var minutes: Int { self == .social ? 20 : 15 }
    }

    static let cooldownDuration: TimeInterval = 60 * 60
    static let windowDuration: TimeInterval = 7 * 24 * 60 * 60

    let id: UUID
    let startsAt: Date
    var phase: Phase

    var endsAt: Date { startsAt.addingTimeInterval(Self.windowDuration) }

    init(startingAt date: Date, phase: Phase = .available) {
        id = UUID()
        let seconds = date.timeIntervalSinceReferenceDate
        startsAt = Date(timeIntervalSinceReferenceDate: phase == .cooldown ? ceil(seconds) : floor(seconds))
        self.phase = phase
    }

    mutating func reached(_ limit: Limit, in window: UUID, at now: Date) {
        guard id == window, now >= startsAt, now < endsAt else { return }
        advance(at: now)
        switch (phase, limit) {
        case (.available, .social):
            phase = .operaOnly
        case (.available, .opera), (.operaOnly, .opera):
            self = UsageCycle(startingAt: now.addingTimeInterval(Self.cooldownDuration), phase: .cooldown)
        default:
            break
        }
    }

    mutating func advance(at now: Date) {
        if phase == .cooldown && now >= startsAt {
            phase = .available
        }
        if now >= endsAt {
            self = UsageCycle(startingAt: now, phase: phase)
        }
    }
}
