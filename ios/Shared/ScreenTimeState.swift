import Darwin
import Foundation
import ManagedSettings

struct SelectedApps: Codable, Equatable {
    let social: Set<ApplicationToken>
    let opera: ApplicationToken

    var all: Set<ApplicationToken> { social.union([opera]) }
    var isValid: Bool { social.count == 3 && !social.contains(opera) }
}

struct ScreenTimeState: Codable, Equatable {
    var apps: SelectedApps?
    private(set) var cycle: UsageCycle?
    var retiredWindows: Set<UUID> = []
    var openOperaBefore: Date?
    var monitoringError: String?

    mutating func setCycle(_ next: UsageCycle?) {
        if let old = cycle, old.id != next?.id {
            retiredWindows.insert(old.id)
            openOperaBefore = nil
            monitoringError = nil
        }
        cycle = next
    }

    mutating func advance(at now: Date) {
        guard var cycle else { return }
        cycle.advance(at: now)
        setCycle(cycle)
    }
}

enum SessionError: LocalizedError {
    case unavailableContainer
    case invalidSelection
    case invalidSchedule

    var errorDescription: String? {
        switch self {
        case .unavailableContainer:
            return "ReFocus couldn’t open its shared app folder. Check the App Group in Xcode."
        case .invalidSelection:
            return "Choose Opera GX, X, and Reddit in the first group, and a different app for Opera."
        case .invalidSchedule:
            return "iOS couldn’t create the monitoring window."
        }
    }
}

struct ScreenTimeStateStore {
    private static let group = "group.com.mtbishmam.refocus.ios"

    func load() throws -> ScreenTimeState {
        try read(in: container())
    }

    @discardableResult
    func update(
        repairShield: Bool = false,
        _ edit: (inout ScreenTimeState) -> Void
    ) throws -> ScreenTimeState {
        let directory = try container()
        let lockPath = directory.appendingPathComponent("session.lock").path
        let fd = open(lockPath, O_CREAT | O_RDWR | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }

        while flock(fd, LOCK_EX) != 0 {
            let failure = errno
            guard failure == EINTR else { throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO) }
        }
        defer { flock(fd, LOCK_UN) }

        let original = try read(in: directory)
        var state = original
        edit(&state)
        if state != original {
            let data = try JSONEncoder().encode(state)
            try data.write(to: stateFile(in: directory), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        if repairShield || original.cycle != state.cycle || original.apps != state.apps {
            applyShield(for: state)
        }
        return state
    }

    private func applyShield(for state: ScreenTimeState) {
        let store = ManagedSettingsStore(named: .init("refocus-ios-session"))
        let applications: Set<ApplicationToken>?
        switch state.cycle?.phase {
        case .operaOnly: applications = state.apps?.social
        case .cooldown: applications = state.apps?.all
        case .available, nil: applications = nil
        }
        store.shield.applications = applications
    }

    private func container() throws -> URL {
        guard let directory = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Self.group) else {
            throw SessionError.unavailableContainer
        }
        return directory
    }

    private func stateFile(in directory: URL) -> URL {
        directory.appendingPathComponent("session.json")
    }

    private func read(in directory: URL) throws -> ScreenTimeState {
        do {
            return try JSONDecoder().decode(ScreenTimeState.self, from: Data(contentsOf: stateFile(in: directory)))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return ScreenTimeState()
        }
    }
}
