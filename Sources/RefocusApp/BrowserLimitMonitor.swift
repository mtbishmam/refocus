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
    var limitSeconds: Int
    var extensionsRemaining: Int
    var extensionOfferDeadline: Date?
    var entertainmentStartedAt: Date?
    var newEntertainmentDeadline: Date?
    var entertainmentStatus: String?
    var entertainmentOffer: RefocusPlusPolicy.EntertainmentOffer?
}

private struct ActiveBrowserTab: Equatable, Sendable {
    var url: String
    var title: String
    var host: String
    var bundleID: String
    var browserName: String
    var windowID: Int?
    var tabID: Int?
    var isPrivate: Bool

    func sameLocation(as other: Self) -> Bool {
        bundleID == other.bundleID && windowID == other.windowID && tabID == other.tabID && url == other.url
    }
}

private enum BrowserAutomationError: LocalizedError {
    case automationDenied(String)
    case script(String)
    case noYouTubeVideo
    case tabChanged

    var errorDescription: String? {
        switch self {
        case .automationDenied(let browser):
            "Allow ReFocus to control \(browser) in System Settings → Privacy & Security → Automation."
        case .script(let message): message
        case .noYouTubeVideo: "Bring a YouTube video to the front in Chrome, Brave, or Safari."
        case .tabChanged: "The browser tab changed during capture. Try again."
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
              return (id of front window as text) & (ASCII character 10) & (index of currentTab as text) & (ASCII character 10) & "unknown" & (ASCII character 10) & (URL of currentTab) & (ASCII character 10) & (name of currentTab)
            end tell
            """
        } else {
            script = """
            tell application id "\(bundleID)"
              if (count of windows) = 0 then return ""
              set currentTab to active tab of front window
              return (id of front window as text) & (ASCII character 10) & (id of currentTab as text) & (ASCII character 10) & (mode of front window) & (ASCII character 10) & (URL of currentTab) & (ASCII character 10) & (title of currentTab)
            end tell
            """
        }
        let output = try run(script, browserName: browserName)
        guard !output.isEmpty else { return nil }
        let pieces = output.split(separator: "\n", maxSplits: 4, omittingEmptySubsequences: false)
        guard pieces.count == 5 else { return nil }
        let urlText = String(pieces[3]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: urlText),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host?.lowercased() else { return nil }
        return ActiveBrowserTab(
            url: url.absoluteString,
            title: String(pieces[4]),
            host: host,
            bundleID: bundleID,
            browserName: browserName,
            windowID: Int(pieces[0]),
            tabID: Int(pieces[1]),
            isPrivate: bundleID != "com.apple.Safari" && pieces[2] != "normal"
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
    private let canUsePlusAI: @MainActor @Sendable () -> Bool
    private let currentRestrictions: @MainActor @Sendable () -> (plus: Bool, entertainment: Bool)
    private let classifyPage: @Sendable (BrowserAIPage) async throws -> YouTubeTitlePreview.Result
    private let onAIStatus: @MainActor @Sendable (String) -> Void
    private var settings = BrowserLimitSettings.default
    private var currentSession: BrowserUsageSession?
    private var lastHeartbeatAt: Date?
    private var closedTabs: [ClosedBrowserTab] = []
    private var isPolling = false
    private var entertainmentStartedAt: Date?
    private var newEntertainmentDeadline: Date?
    private var entertainmentStatus: String?
    private var entertainmentPrompt = RefocusPlusPolicy.EntertainmentPrompt()
    private var offerTab: ActiveBrowserTab?
    private var offerUsesAI = false
    private var isConfirmingEntertainment = false
    private var lastPollAt: Date?
    private var browserRetry: [String: (at: Date, message: String)] = [:]
    private var extensionRevision = 0
    private var isGrantingExtension = false
    private var lastExtensionGrantedAt = Date.distantPast
    private var extensionPrompt = BrowserExtensionPrompt()
    private var visibleExtensionOffer: Date?
    private var activeBudgetDeadline: Date?
    private var aiObservation: (tab: ActiveBrowserTab, since: Date)?
    private struct PageKey: Hashable {
        let exactURL: String
        let page: BrowserAIPage
    }
    private var aiVerdicts: [PageKey: RefocusPlusPolicy.WebsiteClassification] = [:]
    private var aiRequestInFlight = false
    private var aiNextRequestAt = Date.distantPast
    private var aiRetryUntil = Date.distantPast
    private var aiReopenExceptions: [String: Date] = [:]

    init(
        worker: VaultWorker,
        currentRestrictions: @escaping @MainActor @Sendable () -> (plus: Bool, entertainment: Bool),
        canUsePlusAI: @escaping @MainActor @Sendable () -> Bool,
        classifyPage: @escaping @Sendable (BrowserAIPage) async throws -> YouTubeTitlePreview.Result,
        onAIStatus: @escaping @MainActor @Sendable (String) -> Void,
        onState: @escaping @MainActor @Sendable (BrowserLimitMonitorState) -> Void
    ) {
        self.worker = worker
        self.currentRestrictions = currentRestrictions
        self.canUsePlusAI = canUsePlusAI
        self.classifyPage = classifyPage
        self.onAIStatus = onAIStatus
        self.onState = onState
    }

    func prepare() async {
        do {
            try await worker.prepareBrowserUsageTracking()
            closedTabs = try await worker.recentClosedBrowserTabs()
            entertainmentStartedAt = try await worker.entertainmentStartedAt()
            await publish(at: Date())
        } catch {
            await publish(at: Date(), message: "Browser limit storage is unavailable: \(error.localizedDescription)")
        }
    }

    func configure(_ settings: BrowserLimitSettings) async {
        self.settings = settings
        if !settings.enabled {
            entertainmentPrompt.clearOffer()
            offerTab = nil
            await endSession(at: Date())
        }
        browserRetry.removeAll()
    }

    func nextPollDelay() -> TimeInterval {
        guard settings.enabled else { return 2 }
        let now = Date()
        let reset = BrowserUsagePolicy.hour(containing: now).end
        let deadline = min(reset, visibleExtensionOffer ?? activeBudgetDeadline ?? reset,
                           entertainmentPrompt.offer?.deadline ?? reset)
        return max(0.05, min(2, deadline.timeIntervalSince(now)))
    }

    func grantExtension(offeredUntil: Date? = nil) async throws -> Bool {
        guard settings.enabled, !isGrantingExtension else { return false }
        let now = Date()
        if let offeredUntil {
            guard visibleExtensionOffer == offeredUntil,
                  extensionPrompt.canAccept(until: offeredUntil, at: now) else { return false }
        }
        isGrantingExtension = true
        defer { isGrantingExtension = false }
        let granted = try await worker.grantBrowserUsageExtension(at: now)
        if granted {
            extensionRevision += 1
            lastExtensionGrantedAt = now
            extensionPrompt.reset()
        }
        let session = currentSession
        let budget = try? await worker.browserUsageBudget(at: now, activeSessionID: session?.id, limitSeconds: settings.limitSeconds)
        await publish(at: now, domain: session?.host, budget: budget)
        return granted
    }

    // Explicit, read-only sample. It never invokes the tracking or closure path.
    func captureYouTubeTitle() async throws -> String {
        guard let bundleID = await MainActor.run(body: { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }),
              BrowserAppleEvents.supported[bundleID] != nil,
              let tab = try BrowserAppleEvents.activeTab(bundleID: bundleID),
              let title = YouTubeTitlePreview.videoTitle(url: tab.url, title: tab.title) else {
            throw BrowserAutomationError.noYouTubeVideo
        }
        guard await MainActor.run(body: { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }) == bundleID else {
            throw BrowserAutomationError.tabChanged
        }
        return title
    }

    func answerEntertainmentOffer(id: UUID, start: Bool) async {
        guard entertainmentPrompt.offer?.id == id else { return }
        let expectedTab = offerTab
        let usesAI = offerUsesAI
        guard entertainmentPrompt.respond(id: id, at: Date()) else { return }
        offerTab = nil
        guard start else { return }
        isConfirmingEntertainment = true
        extensionRevision += 1
        defer { isConfirmingEntertainment = false }
        let allowed = await currentRestrictions()
        guard allowed.plus && allowed.entertainment else { return }
        if usesAI, !(await canUsePlusAI()) { return }
        let front = await MainActor.run { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
        if let expectedTab {
            guard front == expectedTab.bundleID,
                  let active = try? BrowserAppleEvents.activeTab(bundleID: expectedTab.bundleID),
                  active.sameLocation(as: expectedTab), !usesAI || active == expectedTab,
                  await MainActor.run(body: { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }) == expectedTab.bundleID else { return }
        } else {
            guard front == RefocusPlusPolicy.stremioBundleID else { return }
        }
        do {
            if let started = try await worker.confirmEntertainmentIfReady(at: Date()) {
                entertainmentStartedAt = started
                if case .entertainment(let end) = RefocusPlusPolicy.phase(at: started, startedAt: started) {
                    newEntertainmentDeadline = end
                }
                entertainmentStatus = nil
                await endSession(at: started)
                await publish(at: started)
            }
        } catch {
            entertainmentStatus = "Could not save the entertainment timer: \(error.localizedDescription)"
        }
    }

    func poll(frontmostBundleID: String?, plusEnabled: Bool, entertainmentEnabled: Bool, aiEnabled: Bool,
              entertainmentRules: BrowserLimitSettings) async {
        guard !isPolling, !isConfirmingEntertainment else { return }
        isPolling = true
        defer { isPolling = false }
        let now = Date()
        let sampledExtensionRevision = extensionRevision
        if let lastPollAt, now.timeIntervalSince(lastPollAt) > 8 {
            await endSession(at: lastPollAt)
            aiObservation = nil
        }
        lastPollAt = now

        var tab: ActiveBrowserTab?
        var errorMessage: String?
        if plusEnabled,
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
        let entertainmentRule = plusEnabled && entertainmentEnabled ? tab.flatMap { entertainmentRules.trackedRule(for: $0.url) } : nil
        let stremioIsActive = currentApp == RefocusPlusPolicy.stremioBundleID
        let sampledAt = Date()
        let phase = RefocusPlusPolicy.phase(at: sampledAt, startedAt: entertainmentStartedAt)
        let useAI = plusEnabled && aiEnabled
        let hourlyRule = tab.flatMap { settings.trackedRule(for: $0.url) }
        let configuredBlock = RefocusPlusPolicy.websiteMode(
            phase: phase, entertainmentRule: entertainmentRule, hourlyRule: hourlyRule, deferred: false
        ) == .blocked
        let classification: RefocusPlusPolicy.WebsiteClassification
        if useAI, !configuredBlock, await canUsePlusAI() {
            classification = classifyActiveTab(tab, at: sampledAt)
        } else {
            aiObservation = nil
            classification = useAI ? .unsure : .off
        }
        let aiKey = tab.map { "ai:\($0.url)\n\(YouTubeTitlePreview.normalizedTitle($0.title) ?? "")" }
        let candidate = stremioIsActive ? "app:stremio" : (useAI ? aiKey : entertainmentRule)
        let usesAI = useAI && tab != nil
        if entertainmentPrompt.offer != nil {
            let stillHere = offerTab.map { previous in
                tab.map { usesAI ? $0 == previous : $0.sameLocation(as: previous) } ?? false
            } ?? stremioIsActive
            if !stillHere || candidate == nil || usesAI != offerUsesAI {
                if offerUsesAI || usesAI { entertainmentPrompt.clearOffer() }
                else { entertainmentPrompt.deferCurrent(at: sampledAt) }
            }
        }
        let deferred = candidate.map { entertainmentPrompt.isDeferred($0, at: sampledAt) } ?? false
        let mode = RefocusPlusPolicy.websiteMode(phase: phase, entertainmentRule: entertainmentRule,
                                                hourlyRule: hourlyRule, deferred: deferred,
                                                classification: classification, host: tab?.host,
                                                entertainmentEnabled: entertainmentEnabled)
        let shouldOffer = mode.offersEntertainment || (stremioIsActive && !deferred)
        if phase != .ready || !plusEnabled || !entertainmentEnabled || !shouldOffer {
            entertainmentPrompt.clearOffer()
            offerTab = nil
        } else if let candidate, entertainmentPrompt.offer == nil, !deferred {
            entertainmentPrompt.request(key: candidate, site: tab?.host ?? "Stremio",
                                        supportsHourly: tab != nil,
                                        title: usesAI ? tab.flatMap { YouTubeTitlePreview.normalizedTitle($0.title) } : nil,
                                        at: sampledAt)
            offerTab = tab
            offerUsesAI = usesAI
        }
        switch mode {
        case .blocked:
            aiObservation = nil
            await endSession(at: sampledAt)
            if let tab {
                do {
                    if try await closeAndSave(tab, at: sampledAt, forEntertainment: true) {
                        entertainmentStatus = "Closed and saved a restricted entertainment tab."
                    }
                } catch {
                    entertainmentStatus = "Couldn't close the entertainment tab: \(error.localizedDescription)"
                }
            }
            await publish(at: sampledAt, message: errorMessage)
            return
        case .checking, .ask, .entertainment:
            await endSession(at: sampledAt)
            await publish(at: sampledAt, message: errorMessage)
            return
        case .untracked, .hourly, .hourlyWithOffer:
            break
        }

        guard plusEnabled, settings.enabled, let tab, let domain = mode.hourlyDomain else {
            await endSession(at: now)
            await publish(at: now, message: errorMessage)
            return
        }

        if currentSession?.host != tab.host || currentSession?.browserBundleID != tab.bundleID {
            await endSession(at: now)
            do {
                let budget = try await worker.browserUsageBudget(at: now, activeSessionID: nil, limitSeconds: settings.limitSeconds)
                if budget.availableAt != nil {
                    if mode.offersEntertainment, entertainmentPrompt.offer != nil {
                        await publish(at: now, domain: domain, budget: budget)
                        return
                    }
                    await enforceHourlyLimit(for: tab, domain: domain, at: now, budget: budget, revision: sampledExtensionRevision)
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

        let budget: BrowserUsageBudget
        do {
            budget = try await worker.browserUsageBudget(at: now, activeSessionID: session.id, limitSeconds: settings.limitSeconds)
        } catch {
            await publish(at: now, message: "Could not read local browser usage: \(error.localizedDescription)")
            return
        }
        if budget.used >= budget.limitSeconds && !(mode.offersEntertainment && entertainmentPrompt.offer != nil) {
            await enforceHourlyLimit(for: tab, domain: domain, at: now, budget: budget, revision: sampledExtensionRevision)
        } else {
            await publish(at: now, domain: domain, budget: budget)
        }
    }

    func allowAIReopen(url: String) {
        let now = Date()
        aiReopenExceptions = aiReopenExceptions.filter { $0.value > now }
        aiReopenExceptions[url] = now.addingTimeInterval(600)
    }

    // Only a fresh poll of the exact URL and title can use a verdict.
    private func classifyActiveTab(_ tab: ActiveBrowserTab?, at now: Date) -> RefocusPlusPolicy.WebsiteClassification {
        guard let tab, !tab.isPrivate, tab.windowID != nil, tab.tabID != nil,
              let page = BrowserAIPage(url: tab.url, title: tab.title),
              now >= (aiReopenExceptions[tab.url] ?? .distantPast) else {
            aiObservation = nil
            return .unsure
        }
        if aiObservation?.tab != tab { aiObservation = (tab, now) }
        let key = PageKey(exactURL: tab.url, page: page)
        if let classification = aiVerdicts[key] { return classification }
        let age = now.timeIntervalSince(aiObservation?.since ?? now)
        let fallback: RefocusPlusPolicy.WebsiteClassification = age < BrowserAIPage.maximumRoutingWait
            && now >= aiRetryUntil ? .pending : .unsure
        guard age >= BrowserAIPage.dwell, !aiRequestInFlight, now >= aiNextRequestAt else {
            return fallback
        }
        aiRequestInFlight = true
        aiNextRequestAt = now.addingTimeInterval(BrowserAIPage.requestSpacing)
        Task {
            defer { aiRequestInFlight = false }
            do {
                let result = try await classifyPage(page)
                if aiVerdicts.count >= 256 { aiVerdicts.removeAll(keepingCapacity: true) }
                aiVerdicts[key] = .init(result.verdict)
                let usage = result.usage.map { " Last check: \($0.totalTokens) tokens." } ?? ""
                await onAIStatus("Last classification: \(result.verdict.rawValue).\(usage)")
            } catch is CancellationError {
                return
            } catch {
                aiRetryUntil = Date().addingTimeInterval(BrowserAIPage.retryDelay)
                aiNextRequestAt = aiRetryUntil
                await onAIStatus("\(error.localizedDescription) Normal hourly rules still apply; retrying in a minute.")
            }
        }
        return fallback
    }

    private func enforceHourlyLimit(
        for tab: ActiveBrowserTab, domain: String, at now: Date, budget: BrowserUsageBudget, revision: Int
    ) async {
        let decisionTime = Date()
        let hourEnd = BrowserUsagePolicy.hour(containing: now).end
        guard revision == extensionRevision, !isGrantingExtension, decisionTime < hourEnd else { return }
        let decision = extensionPrompt.decision(at: decisionTime, extensionsRemaining: budget.extensionsRemaining,
                                               resetAt: hourEnd)
        if case .offer(let deadline) = decision {
            await publish(at: now, budget: budget, extensionOffer: deadline,
                          message: "Hourly limit reached. Use +5m before the tab closes.")
            return
        }
        // Stop counting after the offer ends, even if the tab changed before
        // closure. A retry must not extend the cooldown.
        await endSession(at: now)
        guard revision == extensionRevision, !isGrantingExtension else { return }
        do {
            let closed = try await closeAndSave(tab, at: now, hourlyRevision: revision)
            guard revision == extensionRevision, !isGrantingExtension else { return }
            await publish(at: now, budget: budget, message: closed
                ? "Hourly limit reached. Closed and saved the active \(domain) tab from \(tab.browserName)."
                : "The active tab changed before ReFocus could close it. No other tab was closed.")
        } catch {
            await publish(at: now, budget: budget, message: "Limit reached, but ReFocus couldn't close this tab: \(error.localizedDescription)")
        }
    }

    private func closeAndSave(
        _ tab: ActiveBrowserTab, at now: Date, forEntertainment: Bool = false,
        hourlyRevision: Int? = nil
    ) async throws -> Bool {
        let receipt = ClosedBrowserTab(
            url: tab.url, title: tab.title, browserBundleID: tab.bundleID,
            browserName: tab.browserName, closedAt: now
        )
        try await worker.saveClosedBrowserTab(receipt)
        do {
            let restrictions = await currentRestrictions()
            let sameForeground = await MainActor.run {
                NSWorkspace.shared.frontmostApplication?.bundleIdentifier == tab.bundleID
            }
            let eligible = restrictions.plus && (!forEntertainment || restrictions.entertainment) && sameForeground
            let hourlyUnchanged = hourlyRevision.map {
                $0 == extensionRevision && !isGrantingExtension && Date() < BrowserUsagePolicy.hour(containing: now).end
            } ?? true
            if eligible, hourlyUnchanged, try BrowserAppleEvents.closeActiveTab(bundleID: tab.bundleID, expectedURL: tab.url) {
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

    private func endSession(at date: Date) async {
        guard let session = currentSession else { return }
        try? await worker.finishBrowserUsageSession(session.id, at: date)
        currentSession = nil
        lastHeartbeatAt = nil
    }

    private func publish(
        at now: Date, domain: String? = nil,
        budget suppliedBudget: BrowserUsageBudget? = nil, extensionOffer: Date? = nil, message: String? = nil
    ) async {
        let budget: BrowserUsageBudget
        var message = message
        if !settings.enabled {
            budget = BrowserUsageBudget()
        } else if let suppliedBudget {
            budget = suppliedBudget
        } else {
            do {
                budget = try await worker.browserUsageBudget(at: now, activeSessionID: nil, limitSeconds: settings.limitSeconds)
            } catch {
                budget = BrowserUsageBudget(limitSeconds: settings.limitSeconds)
                message = "Could not read local browser usage: \(error.localizedDescription)"
            }
        }
        guard now >= lastExtensionGrantedAt else { return }
        if !settings.enabled || (budget.availableAt == nil && budget.extensionsRemaining > 0) {
            extensionPrompt.reset()
        }
        visibleExtensionOffer = extensionOffer
        activeBudgetDeadline = settings.enabled && domain != nil && budget.used < budget.limitSeconds
            ? now.addingTimeInterval(Double(budget.limitSeconds - budget.used))
            : nil
        let event = newEntertainmentDeadline
        newEntertainmentDeadline = nil
        await onState(BrowserLimitMonitorState(
            usedSeconds: budget.used, activeDomain: domain,
            message: message ?? (settings.enabled
                ? "\(budget.used.formattedDuration) of \(budget.limitSeconds.formattedDuration) used this clock hour."
                : "Hourly website limits are off."),
            closedTabs: closedTabs, sampledAt: now, availableAt: budget.availableAt,
            limitSeconds: budget.limitSeconds, extensionsRemaining: budget.extensionsRemaining,
            extensionOfferDeadline: extensionOffer,
            entertainmentStartedAt: entertainmentStartedAt, newEntertainmentDeadline: event,
            entertainmentStatus: entertainmentStatus, entertainmentOffer: entertainmentPrompt.offer
        ))
    }
}

private extension Int {
    var formattedDuration: String {
        String(format: "%d:%02d", self / 60, self % 60)
    }
}
