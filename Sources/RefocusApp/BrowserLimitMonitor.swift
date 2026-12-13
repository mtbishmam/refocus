import AppKit
import Foundation
import RefocusCore

struct BrowserLimitMonitorState: Sendable {
    var usedSeconds: Int
    var activeDomain: String?
    var message: String
    var closedTabs: [ClosedBrowserTab]
    var sampledAt: Date
    var availableAt: Date?
    var entertainmentStartedAt: Date?
    var newEntertainmentDeadline: Date?
    var entertainmentStatus: String?
}

private struct ActiveBrowserTab: Sendable {
    var url: String
    var title: String
    var host: String
    var bundleID: String
    var browserName: String
}

private enum BrowserAutomationError: LocalizedError {
    case automationDenied(String)
    case script(String)

    var errorDescription: String? {
        switch self {
        case .automationDenied(let browser):
            "Allow ReFocus to control \(browser) in System Settings → Privacy & Security → Automation."
        case .script(let message): message
        }
    }
}

private enum BrowserAppleEvents {
    static let supported: [String: String] = [
        "com.google.Chrome": "Google Chrome",
        "com.brave.Browser": "Brave Browser",
        "com.apple.Safari": "Safari",
    ]

    static func activeTab(bundleID: String) throws -> ActiveBrowserTab? {
        guard let browserName = supported[bundleID] else { return nil }
        let script: String
        if bundleID == "com.apple.Safari" {
            script = """
            tell application id "\(bundleID)"
              if (count of windows) = 0 then return ""
              set currentTab to current tab of front window
              return (URL of currentTab) & (ASCII character 10) & (name of currentTab)
            end tell
            """
        } else {
            script = """
            tell application id "\(bundleID)"
              if (count of windows) = 0 then return ""
              set currentTab to active tab of front window
              return (URL of currentTab) & (ASCII character 10) & (title of currentTab)
            end tell
            """
        }
        let output = try run(script, browserName: browserName)
        guard !output.isEmpty else { return nil }
        let pieces = output.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        let urlText = String(pieces.first ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: urlText),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host?.lowercased() else { return nil }
        return ActiveBrowserTab(
            url: url.absoluteString,
            title: pieces.count > 1 ? String(pieces[1]).trimmingCharacters(in: .whitespacesAndNewlines) : "",
            host: host,
            bundleID: bundleID,
            browserName: browserName
        )
    }

    static func closeActiveTab(bundleID: String, expectedURL: String) throws -> Bool {
        guard let browserName = supported[bundleID] else { return false }
        let expected = appleScriptString(expectedURL)
        let tabExpression = bundleID == "com.apple.Safari"
            ? "current tab of front window" : "active tab of front window"
        let script = """
        tell application id "\(bundleID)"
          if (count of windows) = 0 then return "changed"
          set currentTab to \(tabExpression)
          considering case
            if (URL of currentTab) is \(expected) then
              close currentTab
              return "closed"
            end if
          end considering
          return "changed"
        end tell
        """
        return try run(script, browserName: browserName) == "closed"
    }

    private static func appleScriptString(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private static func run(_ source: String, browserName: String) throws -> String {
        guard let script = NSAppleScript(source: source) else {
            throw BrowserAutomationError.script("Could not prepare browser control for \(browserName).")
        }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if let error {
            let code = (error[NSAppleScript.errorNumber] as? NSNumber)?.intValue
            if code == -1743 || code == -1002 || code == 1002 {
                throw BrowserAutomationError.automationDenied(browserName)
            }
            let detail = error[NSAppleScript.errorMessage] as? String
            throw BrowserAutomationError.script(detail.map { "\(browserName): \($0)" } ?? "Could not read the active tab in \(browserName).")
        }
        return result.stringValue ?? ""
    }
}

actor BrowserLimitMonitor {
    private let worker: VaultWorker
    private let onState: @MainActor @Sendable (BrowserLimitMonitorState) -> Void
    private var settings = BrowserLimitSettings.default
    private var currentSession: BrowserUsageSession?
    private var lastHeartbeatAt: Date?
    private var closedTabs: [ClosedBrowserTab] = []
    private var isPolling = false
    private var entertainmentStartedAt: Date?
    private var newEntertainmentDeadline: Date?
    private var entertainmentStatus: String?
    private var lastStremioRequest = Date.distantPast
    private var isVerifyingStremioQuit = false
    private var stremioIssue: String?
    private var lastPollAt: Date?
    private var browserRetry: [String: (at: Date, message: String)] = [:]

    init(
        worker: VaultWorker,
        onState: @escaping @MainActor @Sendable (BrowserLimitMonitorState) -> Void
    ) {
        self.worker = worker
        self.onState = onState
    }

    func prepare() async {
        do {
            try await worker.prepareBrowserUsageTracking()
            closedTabs = try await worker.recentClosedBrowserTabs()
            entertainmentStartedAt = try await worker.entertainmentStartedAt()
        } catch {
            await publish(at: Date(), message: "Browser limit storage is unavailable: \(error.localizedDescription)")
        }
    }

    func configure(_ settings: BrowserLimitSettings) async {
        self.settings = settings
        if !settings.enabled { await endSession(at: Date()) }
        browserRetry.removeAll()
    }

    func poll(frontmostBundleID: String?, plusEnabled: Bool, entertainmentRules: BrowserLimitSettings) async {
        guard !isPolling else { return }
        isPolling = true
        defer { isPolling = false }
        let now = Date()
        if let lastPollAt, now.timeIntervalSince(lastPollAt) > 8 {
            await endSession(at: lastPollAt)
        }
        lastPollAt = now

        var tab: ActiveBrowserTab?
        var errorMessage: String?
        if settings.enabled || plusEnabled,
           let bundleID = frontmostBundleID,
           BrowserAppleEvents.supported[bundleID] != nil {
            if let retry = browserRetry[bundleID], now < retry.at {
                errorMessage = retry.message
            } else {
                do {
                    tab = try BrowserAppleEvents.activeTab(bundleID: bundleID)
                    browserRetry[bundleID] = nil
                } catch {
                    errorMessage = error.localizedDescription
                    browserRetry[bundleID] = (now.addingTimeInterval(12), error.localizedDescription)
                }
            }
        }

        // Only act on a sample that still belongs to the frontmost app. In
        // particular a permission dialog can outlive a browser activation.
        let currentApp = await MainActor.run { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
        if currentApp != frontmostBundleID { tab = nil }
        let entertainmentTab = tab.flatMap { entertainmentRules.trackedRule(for: $0.url) } != nil
        let stremioIsActive = currentApp == RefocusPlusPolicy.stremioBundleID
        let sampledAt = Date()
        if plusEnabled {
            if let errorMessage { entertainmentStatus = errorMessage }
            if RefocusPlusPolicy.phase(at: sampledAt, startedAt: entertainmentStartedAt) == .ready,
               entertainmentTab || stremioIsActive {
                do {
                    if let started = try await worker.startEntertainmentIfReady(at: sampledAt) {
                        entertainmentStartedAt = started
                        if case .entertainment(let end) = RefocusPlusPolicy.phase(at: sampledAt, startedAt: started) {
                            newEntertainmentDeadline = end
                        }
                        entertainmentStatus = nil
                    } else {
                        entertainmentStartedAt = try await worker.entertainmentStartedAt()
                    }
                } catch {
                    entertainmentStatus = "Could not save the entertainment timer: \(error.localizedDescription)"
                }
            }
            let phase = RefocusPlusPolicy.phase(at: sampledAt, startedAt: entertainmentStartedAt)
            switch phase {
            case .finished, .curfew:
                await closeStremioIfRunning(at: sampledAt)
                if entertainmentTab, let tab {
                    await endSession(at: sampledAt)
                    do {
                        if try await closeAndSave(tab, at: sampledAt) {
                            entertainmentStatus = "Closed and saved a restricted entertainment tab."
                        }
                    } catch {
                        entertainmentStatus = "Couldn't close the entertainment tab: \(error.localizedDescription)"
                    }
                    await publish(at: sampledAt, message: errorMessage)
                    return
                }
            case .ready, .entertainment:
                break
            }
        } else {
            entertainmentStatus = nil
        }

        guard settings.enabled, let tab, let domain = settings.trackedRule(for: tab.url) else {
            await endSession(at: now)
            await publish(at: now, message: errorMessage)
            return
        }

        if currentSession?.host != tab.host || currentSession?.browserBundleID != tab.bundleID {
            await endSession(at: now)
            do {
                let budget = try await worker.browserUsageBudget(at: now, activeSessionID: nil, limitSeconds: settings.limitSeconds)
                if budget.availableAt != nil {
                    await enforceHourlyLimit(for: tab, domain: domain, at: now, budget: budget)
                    return
                }
            } catch {
                await publish(at: now, message: "Could not read local browser usage: \(error.localizedDescription)")
                return
            }
            let session = BrowserUsageSession(
                host: tab.host, browserBundleID: tab.bundleID, browserName: tab.browserName,
                startedAt: now, lastSeenAt: now
            )
            do {
                try await worker.beginBrowserUsageSession(session)
                currentSession = session
                lastHeartbeatAt = now
            } catch {
                await publish(at: now, message: "Could not save local browser usage: \(error.localizedDescription)")
                return
            }
        }

        guard let session = currentSession else { return }
        if let lastHeartbeatAt, now.timeIntervalSince(lastHeartbeatAt) >= 15 {
            do {
                try await worker.heartbeatBrowserUsageSession(session.id, at: now)
                currentSession?.lastSeenAt = now
                self.lastHeartbeatAt = now
            } catch {
                await publish(at: now, message: "Could not update local browser usage: \(error.localizedDescription)")
                return
            }
        }

        let budget: (used: Int, availableAt: Date?)
        do {
            budget = try await worker.browserUsageBudget(at: now, activeSessionID: session.id, limitSeconds: settings.limitSeconds)
        } catch {
            await publish(at: now, message: "Could not read local browser usage: \(error.localizedDescription)")
            return
        }
        if budget.used >= settings.limitSeconds {
            // Stop counting once the budget is exhausted, even if the tab
            // changed or couldn't close. A retry must not extend cooldown.
            await endSession(at: now)
            await enforceHourlyLimit(for: tab, domain: domain, at: now, budget: budget)
        } else {
            await publish(at: now, domain: domain, budget: budget)
        }
    }

    private func enforceHourlyLimit(
        for tab: ActiveBrowserTab, domain: String, at now: Date, budget: (used: Int, availableAt: Date?)
    ) async {
        do {
            let closed = try await closeAndSave(tab, at: now)
            await publish(at: now, budget: budget, message: closed
                ? "Hourly limit reached. Closed and saved the active \(domain) tab from \(tab.browserName)."
                : "The active tab changed before ReFocus could close it. No other tab was closed.")
        } catch {
            await publish(at: now, budget: budget, message: "Limit reached, but ReFocus couldn't close this tab: \(error.localizedDescription)")
        }
    }

    private func closeAndSave(_ tab: ActiveBrowserTab, at now: Date) async throws -> Bool {
        let receipt = ClosedBrowserTab(
            url: tab.url, title: tab.title, browserBundleID: tab.bundleID,
            browserName: tab.browserName, closedAt: now
        )
        try await worker.saveClosedBrowserTab(receipt)
        do {
            let isStillFrontmost = await MainActor.run {
                NSWorkspace.shared.frontmostApplication?.bundleIdentifier == tab.bundleID
            }
            if isStillFrontmost, try BrowserAppleEvents.closeActiveTab(bundleID: tab.bundleID, expectedURL: tab.url) {
                closedTabs = (try? await worker.recentClosedBrowserTabs()) ?? ([receipt] + closedTabs)
                return true
            }
        } catch {
            try? await worker.removeClosedBrowserTab(id: receipt.id)
            throw error
        }
        try await worker.removeClosedBrowserTab(id: receipt.id)
        return false
    }

    private func closeStremioIfRunning(at now: Date) async {
        guard !isVerifyingStremioQuit, now.timeIntervalSince(lastStremioRequest) >= 15 else { return }
        let targets = await MainActor.run {
            NSRunningApplication.runningApplications(withBundleIdentifier: RefocusPlusPolicy.stremioBundleID)
        }
        guard !targets.isEmpty else { stremioIssue = nil; return }
        lastStremioRequest = now
        do {
            try await EntertainmentEnforcer.requestStremioQuit()
            isVerifyingStremioQuit = true
            Task {
                try? await Task.sleep(for: .seconds(6))
                let stillRunning = await MainActor.run { targets.contains { !$0.isTerminated } }
                stremioIssue = stillRunning ? "Stremio did not quit; ReFocus will retry." : nil
                isVerifyingStremioQuit = false
            }
        } catch {
            stremioIssue = "Couldn't quit Stremio: \(error.localizedDescription)"
        }
    }

    private func endSession(at date: Date) async {
        guard let session = currentSession else { return }
        try? await worker.finishBrowserUsageSession(session.id, at: date)
        currentSession = nil
        lastHeartbeatAt = nil
    }

    private func publish(
        at now: Date, domain: String? = nil,
        budget suppliedBudget: (used: Int, availableAt: Date?)? = nil, message: String? = nil
    ) async {
        let budget: (used: Int, availableAt: Date?)
        var message = message
        if !settings.enabled {
            budget = (0, nil)
        } else if let suppliedBudget {
            budget = suppliedBudget
        } else {
            do {
                budget = try await worker.browserUsageBudget(at: now, activeSessionID: nil, limitSeconds: settings.limitSeconds)
            } catch {
                budget = (0, nil)
                message = "Could not read local browser usage: \(error.localizedDescription)"
            }
        }
        let event = newEntertainmentDeadline
        newEntertainmentDeadline = nil
        await onState(BrowserLimitMonitorState(
            usedSeconds: budget.used, activeDomain: domain,
            message: message ?? (settings.enabled
                ? "\(budget.used.formattedDuration) of \(settings.minutesPerRollingHour):00 used this rolling hour."
                : "Hourly website limits are off."),
            closedTabs: closedTabs, sampledAt: now, availableAt: budget.availableAt,
            entertainmentStartedAt: entertainmentStartedAt, newEntertainmentDeadline: event,
            entertainmentStatus: stremioIssue ?? entertainmentStatus
        ))
    }
}

private extension Int {
    var formattedDuration: String {
        String(format: "%d:%02d", self / 60, self % 60)
    }
}
