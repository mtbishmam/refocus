import Foundation

@main
struct UsageCycleChecks {
    static func main() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let fresh = UsageCycle(startingAt: start)
        let minute: TimeInterval = 60

        var socialFirst = fresh
        socialFirst.reached(.social, in: fresh.id, at: start + 20 * minute)
        precondition(socialFirst.phase == .operaOnly)
        precondition(socialFirst.id == fresh.id, "The Opera allowance stays attached to the same window.")

        socialFirst.reached(.opera, in: fresh.id, at: start + 35 * minute)
        precondition(socialFirst.phase == .cooldown)
        precondition(socialFirst.startsAt == start + 95 * minute)
        precondition(socialFirst.id != fresh.id)

        var operaFirst = fresh
        operaFirst.reached(.opera, in: fresh.id, at: start + 15 * minute)
        precondition(operaFirst.phase == .cooldown)
        precondition(operaFirst.startsAt == start + 75 * minute)

        let encoded = try JSONEncoder().encode(operaFirst)
        var restored = try JSONDecoder().decode(UsageCycle.self, from: encoded)
        precondition(restored == operaFirst, "The registered activity identity must survive a process restart.")

        restored.reached(.opera, in: fresh.id, at: start + 16 * minute)
        restored.reached(.opera, in: restored.id, at: start + 17 * minute)
        restored.advance(at: operaFirst.startsAt - 1)
        precondition(restored == operaFirst, "Duplicate and early callbacks must leave the cooldown intact.")

        restored.advance(at: operaFirst.startsAt)
        precondition(restored.phase == .available)
        precondition(restored.id == operaFirst.id, "Recovery must use the already scheduled window.")
        restored.reached(.social, in: fresh.id, at: operaFirst.startsAt + 20 * minute)
        precondition(restored.phase == .available, "A stale callback must not shield a new session.")

        let weekend = restored.endsAt
        restored.advance(at: weekend)
        precondition(restored.id != operaFirst.id)
        precondition(restored.startsAt == weekend)
        precondition(restored.phase == .available)

        var operaOnly = fresh
        operaOnly.reached(.social, in: fresh.id, at: start + 20 * minute)
        operaOnly.advance(at: fresh.endsAt)
        precondition(operaOnly.phase == .operaOnly)
        print("ReFocus iOS session checks passed.")
    }
}
