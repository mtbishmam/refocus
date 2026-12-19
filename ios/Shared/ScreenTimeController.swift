import DeviceActivity
import Foundation
import OSLog

struct ScreenTimeController {
    private let stateStore = ScreenTimeStateStore()
    private let center = DeviceActivityCenter()
    private let log = Logger(subsystem: "com.mtbishmam.refocus.ios", category: "ScreenTime")
    private static let activityPrefix = "ReFocus.session."

    func enable(with apps: SelectedApps) throws -> ScreenTimeState {
        guard apps.isValid else { throw SessionError.invalidSelection }
        try stateStore.update { state in
            guard state.cycle == nil else { return }
            state.apps = apps
            state.setCycle(UsageCycle(startingAt: .now))
        }
        return try refresh()
    }

    func disable(authorizationRevoked: Bool = false) throws -> ScreenTimeState {
        let state = try stateStore.update(repairShield: true) { state in
            // The in-app switch is available while both allowances are open.
            guard authorizationRevoked || (state.cycle?.phase != .cooldown && state.cycle?.phase != .operaOnly) else { return }
            state.setCycle(nil)
            if authorizationRevoked {
                state.apps = nil
            }
        }
        try stopRetiredWindows(in: state)
        return try stateStore.load()
    }

    // Called from the host to repair a missed callback or a failed registration.
    func refresh() throws -> ScreenTimeState {
        let state = try stateStore.update(repairShield: true) { $0.advance(at: .now) }
        try stopRetiredWindows(in: state)
        if let cycle = state.cycle, !center.activities.contains(activity(for: cycle.id)) {
            try install(state)
        }
        return try stateStore.load()
    }

    func consumeOperaHandoff() throws -> Bool {
        var shouldOpen = false
        try stateStore.update { state in
            if let expires = state.openOperaBefore {
                shouldOpen = state.cycle?.phase == .operaOnly && Date.now < expires
            }
            state.openOperaBefore = nil
        }
        return shouldOpen
    }

    func limitReached(_ event: DeviceActivityEvent.Name, activity: DeviceActivityName) {
        guard let limit = UsageCycle.Limit(rawValue: event.rawValue), let id = windowID(activity) else { return }
        handle("limit callback") {
            var replacedWindow = false
            let state = try stateStore.update { state in
                guard var cycle = state.cycle, cycle.id == id else { return }
                cycle.reached(limit, in: id, at: .now)
                replacedWindow = cycle.id != id
                state.setCycle(cycle)
            }
            // The Opera callback creates the next window, scheduled to begin after the cooldown.
            if replacedWindow {
                try install(state)
            }
        }
    }

    func intervalStarted(_ activity: DeviceActivityName) {
        guard let id = windowID(activity) else { return }
        handle("interval start") {
            let state = try stateStore.update { state in
                guard state.cycle?.id == id else { return }
                state.advance(at: .now)
            }
            if state.cycle?.id == id {
                try stopRetiredWindows(in: state)
            }
        }
    }

    func intervalEnded(_ activity: DeviceActivityName) {
        guard let id = windowID(activity) else { return }
        handle("interval end") {
            var replacedWindow = false
            let state = try stateStore.update { state in
                guard let cycle = state.cycle, cycle.id == id, Date.now >= cycle.endsAt else { return }
                state.advance(at: .now)
                replacedWindow = state.cycle?.id != id
            }
            if replacedWindow {
                try install(state)
            }
        }
    }

    private func install(_ state: ScreenTimeState) throws {
        guard let cycle = state.cycle, let apps = state.apps, apps.isValid,
              try stateStore.load().cycle?.id == cycle.id else { return }

        // Device Activity can call back while a schedule is being registered. No state lock
        // is held across calls to the service, and each replacement uses a fresh identity.
        let name = activity(for: cycle.id)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let fields: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]
        let schedule = DeviceActivitySchedule(
            intervalStart: calendar.dateComponents(fields.union([.calendar, .timeZone]), from: cycle.startsAt),
            intervalEnd: calendar.dateComponents(fields.union([.calendar, .timeZone]), from: cycle.endsAt),
            repeats: false
        )
        let events: [DeviceActivityEvent.Name: DeviceActivityEvent] = [
            .init(UsageCycle.Limit.social.rawValue): .init(
                applications: apps.social,
                threshold: DateComponents(minute: UsageCycle.Limit.social.minutes),
                includesPastActivity: false
            ),
            .init(UsageCycle.Limit.opera.rawValue): .init(
                applications: [apps.opera],
                threshold: DateComponents(minute: UsageCycle.Limit.opera.minutes),
                includesPastActivity: false
            ),
        ]
        do {
            guard schedule.nextInterval != nil else { throw SessionError.invalidSchedule }
            try center.startMonitoring(name, during: schedule, events: events)
            let latest = try stateStore.update { state in
                guard state.cycle?.id == cycle.id else { return }
                state.monitoringError = nil
            }
            if latest.cycle?.id != cycle.id {
                center.stopMonitoring([name])
            }
        } catch {
            _ = try? stateStore.update { state in
                guard state.cycle?.id == cycle.id else { return }
                state.monitoringError = error.localizedDescription
            }
            throw error
        }
    }

    private func stopRetiredWindows(in state: ScreenTimeState) throws {
        guard !state.retiredWindows.isEmpty else { return }
        center.stopMonitoring(state.retiredWindows.map(activity(for:)))
        try stateStore.update { $0.retiredWindows.subtract(state.retiredWindows) }
    }

    private func activity(for id: UUID) -> DeviceActivityName {
        DeviceActivityName(Self.activityPrefix + id.uuidString)
    }

    private func windowID(_ activity: DeviceActivityName) -> UUID? {
        guard activity.rawValue.hasPrefix(Self.activityPrefix) else { return nil }
        return UUID(uuidString: String(activity.rawValue.dropFirst(Self.activityPrefix.count)))
    }

    private func handle(_ label: String, _ work: () throws -> Void) {
        do {
            try work()
        } catch {
            log.error("Could not process \(label, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }
}
