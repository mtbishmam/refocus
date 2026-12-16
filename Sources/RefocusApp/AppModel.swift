import AppKit
import Combine
import Foundation
import ServiceManagement
import RefocusCore

enum DashboardTab: Hashable {
    case agenda
    case today
    case tomorrow
    case streaks
    case diff
    case reminders
    case settings
}

@MainActor
final class ClockDisplay: ObservableObject {
    @Published var snapshot = WallClock().snapshot(at: Date())
}

@MainActor
final class AppModel: ObservableObject {
    // The exact clock is internal state. Publishing it every second invalidates
    // the entire dashboard tree, which makes unrelated AppKit text input lag.
    // ClockDisplay publishes the lightweight timer snapshot to the few views
    // that actually render a live clock.
    private(set) var now = Date()
    let clockDisplay = ClockDisplay()
    @Published var tasks: [PlanTask] = []
    @Published var agendaTasks: [AgendaTask] = []
    @Published var tomorrowTasks: [PlanTask] = []
    @Published var taskTemplates: [PlanTask] = []
    @Published var tomorrowValidationIssues: [PlanValidationIssue] = []
    @Published var tomorrowIsDirty = false
    @Published var isSavingTomorrow = false
    @Published var planMessage = "Loading ReFocus…"
    @Published var validationIssues: [PlanValidationIssue] = []
    @Published var dayProfile = RoutineProfileResolver().profile(for: Date())
    @Published var activeSegment = PlanValidator().segment(at: Date())
    @Published var isArmed = false
    @Published var isBreakVisible = false
    @Published private(set) var screenBreakGate: ScreenBreakGate?
    @Published var noPlanBlockEnabled: Bool = UserDefaults.standard.object(forKey: "refocus.noPlanBlock.enabled") as? Bool ?? true {
        didSet {
            guard oldValue != noPlanBlockEnabled else { return }
            UserDefaults.standard.set(noPlanBlockEnabled, forKey: "refocus.noPlanBlock.enabled")
            tick(at: now)
        }
    }
    @Published var currentCheckIn: CheckIn?
    @Published private(set) var screenBreakSkipsUsed = 0
    @Published private(set) var unplannedWorkBlocksUsed = 0
    @Published private(set) var isStartingUnplannedWorkBlock = false
    @Published var streakDefinitions: [StreakDefinition] = []
    @Published var streakSummaries: [StreakSummary] = []
    @Published var dailyFieldDefinitions: [DailyFieldDefinition] = []
    @Published var dailyFieldValues: [String: String] = [:]
    @Published var dailyMetricHistory: [DailyFieldValue] = []
    @Published var dailyDashboardAnalytics = DailyDashboardAnalytics()
    @Published var diffDate = WallClock.dhakaCalendar().startOfDay(for: Date())
    @Published var diffInitialSnapshots: PlanSnapshots?
    @Published var diffFinalSnapshot: FinalSnapshotAvailability = .pending
    @Published var errorMessage: String?
    @Published var launchAtLogin = false
    @Published var planIsDirty = false
    @Published var requiredCycleMinimum = 10
    @Published var isSavingPlan = false
    @Published var isEditingPlan = true
    @Published private(set) var hasPersistedToday = false
    @Published private(set) var initialSegments: Set<PlanningSegment> = []
    @Published var collapsedTaskIDs: Set<UUID> = []
    @Published var requestedTaskNameFocusID: UUID?
    @Published private(set) var taskUndoRevision = 0
    /// Completed tasks are visible by default; this only hides them when enabled.
    @Published var hideCompleted = false
    @Published var isSavingQuickNote = false
    @Published var quickNoteError: String?
    @Published private(set) var quickNoteDumpPath = "Not connected"
    @Published private(set) var quickNoteExportMessage = "Choose your Obsidian dump.md."
    @Published private(set) var quickNoteExportIssue: String?
    private var quickNoteSubmissionID: UUID?
    @Published var voiceShortcutPreset: VoiceShortcutPreset = VoiceShortcutPreset(
        rawValue: UserDefaults.standard.string(forKey: "refocus.voice.shortcut") ?? ""
    ) ?? .defaultPreset {
        didSet {
            guard oldValue != voiceShortcutPreset else { return }
            UserDefaults.standard.set(voiceShortcutPreset.rawValue, forKey: "refocus.voice.shortcut")
            voiceShortcutChangeHandler?(voiceShortcutPreset)
        }
    }
    @Published private(set) var voiceIsRecording = false
    @Published private(set) var voiceIsTranscribing = false
    @Published private(set) var voiceHasPendingTranscription = false
    @Published private(set) var voiceMicrophoneIsRequesting = false
    @Published private(set) var voiceStatus = "Hold the shortcut to record."
    @Published private(set) var voiceShortcutStatus = "Registering voice shortcut…"
    @Published private(set) var voiceNotesDestinationPath = "Not connected"
    @Published private(set) var voiceNoteExportMessage = "Voice transcripts use the dump.md selected in Quick Note Settings."
    @Published private(set) var voiceNoteExportIssue: String?
    @Published var browserLimitSettings = BrowserLimitSettings.default
    @Published var browserLimitDomainsDraft = BrowserLimitSettings.default.trackedDomains.joined(separator: ", ")
    @Published private(set) var browserLimitUsageSeconds = 0
    @Published private(set) var browserLimitActiveDomain: String?
    @Published private(set) var browserLimitSampledAt = Date()
    @Published private(set) var browserLimitAvailableAt: Date?
    @Published private(set) var browserLimitBudgetSeconds = BrowserLimitSettings.default.limitSeconds
    @Published private(set) var browserExtensionsRemaining = 0
    @Published private(set) var isGrantingBrowserExtension = false
    @Published private(set) var browserExtensionIssue: String?
    @Published private(set) var browserLimitStatus = "Website limits are off; no browser URLs are being read."
    @Published private(set) var closedBrowserTabs: [ClosedBrowserTab] = []
    @Published private(set) var refocusPlusEnabled = UserDefaults.standard.bool(forKey: "refocus.plus.enabled")
    @Published private(set) var refocusPlusAIEnabled = UserDefaults.standard.bool(forKey: "refocus.plus.ai.enabled")
    @Published private(set) var refocusPlusAIStatus = "Waiting for an active browser tab."
    @Published private(set) var entertainmentStartedAt: Date?
    @Published private(set) var entertainmentStatus: String?
    @Published private(set) var entertainmentAppIssue: String?
    private static func loadEntertainmentRules() -> BrowserLimitSettings {
        BrowserLimitSettings(trackedDomains: EntertainmentSiteDefaults.rules
            + (UserDefaults.standard.stringArray(forKey: "refocus.plus.additionalRules") ?? []))
    }
    @Published private(set) var entertainmentRuleCount = AppModel.loadEntertainmentRules().trackedDomains.count
    private var entertainmentRules = AppModel.loadEntertainmentRules()
    var entertainmentRuleSummary: String { entertainmentRules.trackedDomains.joined(separator: ", ") }
    private let entertainmentNotice = EntertainmentNotice()
    private let browserExtensionNotice = BrowserExtensionNotice()
    private let entertainmentAppMonitor = EntertainmentAppMonitor()
    var voiceShortcutChangeHandler: ((VoiceShortcutPreset) -> Void)?
    private var pendingVoiceRecording: (id: String, url: URL, recordedAt: Date)?
    private var voiceTranscriptionTask: Task<Void, Never>?
    private let audioTranscriptionClient = OpenAIAudioTranscriptionClient()
    @Published var cloudPairingToken = ""
    @Published var cloudSyncPaired = false
    @Published var isConnectingCloud = false
    @Published var cloudConnectionMessage: String?
    @Published var cloudSyncStatus = "Checking pairing"
    @Published var cloudSyncPendingCount = 0
    @Published var cloudSyncLastSuccess: Date?
    @Published var cloudSyncIssue: String?
    @Published var selectedDashboardTab: DashboardTab = .today
    @Published var aiSplitPresented = false
    @Published var aiDraft = ""
    @Published var aiMessages: [AIChatMessage] = []
    @Published var aiIsResponding = false
    @Published var aiStatus = "Ready"
    @Published var openAIKeyDraft = ""
    @Published var openAIKeyConfigured = false
    @Published private(set) var openAIModel = "gpt-5.4-mini"
    @Published var aiPreferencesDraft = ReFocusAIPreferences.defaultDocument
    @Published private(set) var aiDailyUsage = AITokenUsage.zero
    @Published var aiPreferencesStatus = "Saved locally"
    @Published var reminders: [ReminderDefinition] = []
    @Published private(set) var dueReminders: [ReminderOccurrence] = []
    @Published private(set) var activeReminder: ReminderOccurrence?
    @Published private(set) var weightAnalysisOffered = false
    @Published private(set) var reminderIsSaving = false
    @Published private(set) var cycleReviewFollowUpID: String?

    private let clock = WallClock()
    private let resolver = RoutineProfileResolver()
    private let validator = PlanValidator()
    private var worker: VaultWorker?
    private var watchers: [VaultWatcher] = []
    private var ticker: Task<Void, Never>?
    private var browserLimitTask: Task<Void, Never>?
    private var browserLimitMonitor: BrowserLimitMonitor?
    private var reloadGeneration = 0
    private var cloudSyncTicker: Task<Void, Never>?
    private var aiResponseTask: Task<Void, Never>?
    private var aiContextWasLoadedForRequest = false
    private var aiRelevantDates: [Date] = []
    private var aiDisplacementReceipts: [String] = []
    private var saveTask: Task<Void, Never>?
    private var breakTaskSaveTask: Task<Void, Never>?
    private var agendaSaveTask: Task<Void, Never>?
    private var agendaPlanSaveTask: Task<Void, Never>?
    private var agendaTomorrowSaveTask: Task<Void, Never>?
    private var rescheduleTaskQueue: Task<Void, Never>?
    private var dailyFieldSaveTasks: [String: Task<Void, Never>] = [:]
    private var reminderSaveTasks: [String: Task<Void, Never>] = [:]
    private var lastScreenBreakCycleStart: Date?
    private var overlayPauseUntil: Date?
    private var unplannedWorkQuotaKey = ""
    private var attemptedFinalCaptureDay: Date?
    private var baselineTasks: [PlanTask] = []
    private var tomorrowBaselineTasks: [PlanTask] = []
    private var knownTaskIDs: Set<UUID> = []
    private var userRequestedEditing = false
    private let taskUndoManager: UndoManager = {
        let manager = UndoManager()
        manager.levelsOfUndo = 100
        return manager
    }()
    private lazy var overlayController = BreakOverlayController()
    private let openAIClient = OpenAIResponsesClient()
    private var openAIKeyProbe: Task<Void, Never>?

    init() {
        // ReFocus deliberately uses one fast, tool-capable model. Persist the
        // choice so existing installations migrate away from older defaults.
        UserDefaults.standard.set(openAIModel, forKey: "refocus.openai.model")
        unplannedWorkQuotaKey = Self.unplannedWorkQuotaKey(at: now)
        pendingVoiceRecording = Self.loadPendingVoiceRecording()
        if pendingVoiceRecording != nil {
            voiceHasPendingTranscription = true
            voiceStatus = "A saved recording is waiting to be transcribed."
        }
        configureLocalStorage()
        refreshLoginStatus()
        startTicker()
        // A changed app signature can make macOS wait for Keychain approval.
        // Do not delay the local ticker and curfew on that optional service.
        // The cloud sync worker already loads its credentials off MainActor.
        openAIKeyProbe = Task { [weak self] in
            let configured = await Task.detached { OpenAIKeychain.load() != nil }.value
            guard !Task.isCancelled else { return }
            self?.openAIKeyConfigured = configured
        }
    }

    deinit {
        ticker?.cancel()
        openAIKeyProbe?.cancel()
        browserLimitTask?.cancel()
        cloudSyncTicker?.cancel()
        aiResponseTask?.cancel()
        voiceTranscriptionTask?.cancel()
        saveTask?.cancel()
        breakTaskSaveTask?.cancel()
        agendaSaveTask?.cancel()
        agendaPlanSaveTask?.cancel()
        agendaTomorrowSaveTask?.cancel()
        rescheduleTaskQueue?.cancel()
        dailyFieldSaveTasks.values.forEach { $0.cancel() }
        reminderSaveTasks.values.forEach { $0.cancel() }
    }

    func saveOpenAISettings() {
        do {
            if !openAIKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try OpenAIKeychain.save(openAIKeyDraft)
                openAIKeyProbe?.cancel()
                openAIKeyDraft = ""
                openAIKeyConfigured = true
            }
            UserDefaults.standard.set(openAIModel, forKey: "refocus.openai.model")
            aiStatus = "OpenAI settings saved"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func setBrowserLimitEnabled(_ enabled: Bool) {
        browserLimitSettings.enabled = enabled
        saveBrowserLimitSettings()
    }

    func saveBrowserLimitSettings() {
        let domains = BrowserLimitSettings.normalizedDomains(
            browserLimitDomainsDraft.split(separator: ",").map(String.init)
        )
        guard !domains.isEmpty else {
            browserLimitStatus = "Add at least one valid site or path, such as instagram.com or youtube.com/shorts."
            return
        }
        guard let worker else {
            browserLimitStatus = "ReFocus local storage is unavailable."
            return
        }
        let settings = BrowserLimitSettings(
            enabled: browserLimitSettings.enabled,
            minutesPerHour: browserLimitSettings.minutesPerHour,
            trackedDomains: domains
        )
        Task { [weak self] in
            do {
                try await worker.saveBrowserLimitSettings(settings)
                await self?.browserLimitMonitor?.configure(settings)
                self?.browserLimitSettings = settings
                self?.browserLimitDomainsDraft = settings.trackedDomains.joined(separator: ", ")
                if !settings.enabled {
                    self?.browserLimitStatus = "Website limits are off; no browser URLs are being read."
                }
            } catch {
                self?.browserLimitStatus = "Could not save browser limits: \(error.localizedDescription)"
            }
        }
    }

    func openBrowserAutomationSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") else { return }
        NSWorkspace.shared.open(url)
    }

    func extendBrowserLimit(offeredUntil: Date? = nil) {
        guard browserLimitSettings.enabled, browserExtensionsRemaining > 0,
              !isGrantingBrowserExtension, let browserLimitMonitor else { return }
        isGrantingBrowserExtension = true
        browserExtensionIssue = nil
        Task { [weak self] in
            guard let self else { return }
            defer { isGrantingBrowserExtension = false }
            do {
                _ = try await browserLimitMonitor.grantExtension(offeredUntil: offeredUntil)
            } catch {
                browserExtensionIssue = "Could not add extension: \(error.localizedDescription)"
            }
        }
    }

    func captureYouTubeTitleForPreview() async throws -> String {
        guard let browserLimitMonitor else { throw OpenAIChatError.api("Browser support isn’t ready. Try opening ReFocus again.") }
        return try await browserLimitMonitor.captureYouTubeTitle()
    }

    func previewYouTubeTitle(_ title: String) async throws -> YouTubeTitlePreview.Result {
        let requestedAt = Date()
        let result = try await openAIClient.previewYouTubeTitle(title, model: openAIModel)
        await recordBrowserAIUsage(result, requestedAt: requestedAt)
        return result
    }

    private func classifyPageForPlusAI(_ page: BrowserAIPage) async throws -> YouTubeTitlePreview.Result {
        let requestedAt = Date()
        let result = try await openAIClient.classifyActivePage(page, model: openAIModel)
        await recordBrowserAIUsage(result, requestedAt: requestedAt)
        return result
    }

    private func recordBrowserAIUsage(_ result: YouTubeTitlePreview.Result, requestedAt: Date) async {
        if let usage = result.usage, usage.totalTokens > 0, let worker,
           let daily = try? await worker.recordAIUsage(promptID: UUID(), on: requestedAt, usage: usage),
           WallClock.dhakaCalendar().isDate(requestedAt, inSameDayAs: Date()) {
            aiDailyUsage = daily
        }
    }

    private var canUsePlusAI: Bool { refocusPlusEnabled && refocusPlusAIEnabled && openAIKeyConfigured }

    private static let isInstalledCopy = Bundle.main.bundleURL.resolvingSymlinksInPath().path == "/Applications/ReFocus.app"
    var canRegisterLaunchAtLogin: Bool { Self.isInstalledCopy }

    func setRefocusPlusAIEnabled(_ enabled: Bool) {
        guard !enabled || (refocusPlusEnabled && openAIKeyConfigured) else { return }
        refocusPlusAIEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "refocus.plus.ai.enabled")
        refocusPlusAIStatus = "Waiting for an active browser tab."
    }

    func setRefocusPlusEnabled(_ enabled: Bool) {
        guard enabled != refocusPlusEnabled else { return }
        refocusPlusEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "refocus.plus.enabled")
        if enabled {
            if canRegisterLaunchAtLogin, SMAppService.mainApp.status == .notRegistered {
                do { try SMAppService.mainApp.register() }
                catch { errorMessage = "ReFocus Plus is enabled, but couldn’t register for login: \(error.localizedDescription)" }
            }
            refreshLoginStatus()
        } else {
            entertainmentNotice.dismiss()
        }
        tick()
    }

    func addEntertainmentRules(_ text: String) -> Bool {
        let additions = BrowserLimitSettings.normalizedDomains(
            text.split(whereSeparator: { $0.isWhitespace || $0 == "," }).map(String.init)
        )
        guard !additions.isEmpty else { return false }
        let extra = UserDefaults.standard.stringArray(forKey: "refocus.plus.additionalRules") ?? []
        UserDefaults.standard.set(BrowserLimitSettings.normalizedDomains(extra + additions), forKey: "refocus.plus.additionalRules")
        entertainmentRules = Self.loadEntertainmentRules()
        entertainmentRuleCount = entertainmentRules.trackedDomains.count
        return true
    }

    func reopenClosedBrowserTab(_ tab: ClosedBrowserTab) {
        guard let url = URL(string: tab.url), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            browserLimitStatus = "That saved tab does not contain a valid web URL."
            return
        }
        Task { [weak self] in
            guard let self else { return }
            await browserLimitMonitor?.allowAIReopen(url: tab.url)
            NSWorkspace.shared.open(url)
        }
    }

    func pasteOpenAIKey() {
        guard let value = NSPasteboard.general.string(forType: .string) else {
            errorMessage = "The clipboard does not contain text."
            return
        }
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            errorMessage = "The clipboard does not contain an OpenAI API key."
            return
        }
        openAIKeyDraft = clean
        aiStatus = "API key ready to save"
    }

    func removeOpenAIKey() {
        openAIKeyProbe?.cancel()
        OpenAIKeychain.remove()
        openAIKeyDraft = ""
        openAIKeyConfigured = false
        aiStatus = "API key removed"
    }

    func cancelAIResponse() {
        aiResponseTask?.cancel()
        aiResponseTask = nil
        aiIsResponding = false
        aiStatus = "Stopped"
        if let index = aiMessages.indices.last, aiMessages[index].role == .assistant {
            aiMessages[index].isStreaming = false
        }
    }

    func closeAISplit() {
        aiSplitPresented = false
    }

    func dashboardTabDidChange() {
        if selectedDashboardTab == .reminders {
            aiSplitPresented = false
            refreshDueReminders(repeatPrompt: true)
        }
    }

    func sendAIMessage(_ suppliedPrompt: String? = nil) {
        // Wake/sleep and a long-running process must never leave an AI prompt
        // anchored to yesterday. Refresh the Dhaka clock before interpreting
        // relative words such as current, today, and next.
        tick(at: Date())
        let prompt = (suppliedPrompt ?? aiDraft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, !aiIsResponding else { return }
        if activeReminder != nil {
            answerActiveReminder(prompt)
            return
        }
        if weightAnalysisOffered {
            if Self.isAffirmative(prompt) {
                aiDraft = ""
                weightAnalysisOffered = false
                requestWeightAnalysis()
                return
            }
            if Self.isNegative(prompt) {
                aiDraft = ""
                weightAnalysisOffered = false
                aiMessages.append(AIChatMessage(role: .user, text: prompt))
                aiMessages.append(AIChatMessage(role: .assistant, text: "Okay — today’s weight is saved."))
                return
            }
        }
        guard worker != nil else {
            errorMessage = "ReFocus local storage is unavailable."
            return
        }
        guard openAIKeyConfigured else {
            selectedDashboardTab = .settings
            errorMessage = "Add your OpenAI API key in Settings before using ReFocus AI."
            return
        }
        let history = compactAIHistory()
        aiDraft = ""
        if selectedDashboardTab != .reminders { aiSplitPresented = true }
        aiMessages.append(AIChatMessage(role: .user, text: prompt))
        let assistantID = UUID()
        aiMessages.append(AIChatMessage(id: assistantID, role: .assistant, text: "", isStreaming: true))
        aiIsResponding = true
        aiStatus = "Thinking"
        aiContextWasLoadedForRequest = false
        aiRelevantDates = [now]
        aiDisplacementReceipts = []

        aiResponseTask?.cancel()
        aiResponseTask = Task { [weak self] in
            guard let self, let worker = self.worker else { return }
            do {
                let requestContext = try await worker.loadAIRequestContext(prompt: prompt, on: self.now)
                self.aiContextWasLoadedForRequest = true
                let instructions = self.aiInstructions(context: requestContext)
                try await self.openAIClient.respond(
                    history: history,
                    prompt: prompt,
                    instructions: instructions,
                    model: self.openAIModel,
                    executeTool: { [weak self] name, arguments in
                        guard let self else { throw CancellationError() }
                        return try await self.performAITool(name: name, arguments: arguments, userPrompt: prompt)
                    },
                    onEvent: { event in
                        await self.applyAIEvent(event, messageID: assistantID)
                    }
                )
                guard !Task.isCancelled else { return }
                let unscheduled = (try? await worker.unscheduledSummary(on: self.aiRelevantDates)) ?? []
                self.appendAIVerifiedScheduleFooter(
                    messageID: assistantID,
                    displacementReceipts: self.aiDisplacementReceipts,
                    unscheduled: unscheduled
                )
                self.finishAIMessage(id: assistantID)
            } catch is CancellationError {
                self.finishAIMessage(id: assistantID, status: "Stopped")
            } catch {
                if let index = self.aiMessages.firstIndex(where: { $0.id == assistantID }) {
                    let failureMessage = "I couldn’t complete that request: " + error.localizedDescription
                    if self.aiMessages[index].text.isEmpty {
                        self.aiMessages[index].text = failureMessage
                    } else {
                        self.aiMessages[index].text += "\n\n" + failureMessage
                    }
                }
                let unscheduled = (try? await worker.unscheduledSummary(on: self.aiRelevantDates)) ?? []
                self.appendAIVerifiedScheduleFooter(
                    messageID: assistantID,
                    displacementReceipts: self.aiDisplacementReceipts,
                    unscheduled: unscheduled
                )
                self.finishAIMessage(id: assistantID, status: "Failed")
            }
        }
    }

    func addReminder() {
        let nextPosition = (reminders.map(\.position).max() ?? -1) + 1
        let reminder = ReminderDefinition(
            title: "New Reminder", question: "What would you like to record?",
            startMinute: 360, position: nextPosition
        )
        reminders.append(reminder)
        saveReminder(reminder)
    }

    func saveReminder(_ reminder: ReminderDefinition) {
        guard let worker else { return }
        reminderSaveTasks[reminder.id]?.cancel()
        reminderSaveTasks[reminder.id] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            do {
                self?.reminders = try await worker.saveReminder(reminder)
                self?.refreshDueReminders()
            } catch {
                self?.errorMessage = "Could not save reminder: \(error.localizedDescription)"
            }
        }
    }

    func deleteReminder(_ reminder: ReminderDefinition) {
        guard let worker else { return }
        reminderSaveTasks[reminder.id]?.cancel()
        Task { [weak self] in
            do {
                self?.reminders = try await worker.deleteReminder(id: reminder.id)
                self?.refreshDueReminders()
            } catch {
                self?.errorMessage = "Could not delete reminder: \(error.localizedDescription)"
            }
        }
    }

    func refreshDueReminders(cycleStart: Date? = nil, repeatPrompt: Bool = false) {
        guard let worker else { return }
        let requestDate = now
        Task { [weak self] in
            guard let self else { return }
            do {
                let due = try await worker.dueReminders(at: requestDate, cycleStart: cycleStart)
                self.dueReminders = due
                self.activeReminder = due.first
                if let followUpID = self.cycleReviewFollowUpID,
                   due.allSatisfy({ $0.id != followUpID }) {
                    self.cycleReviewFollowUpID = nil
                }
                guard repeatPrompt, !due.isEmpty else { return }
                let questions = due.map { occurrence in
                    let time = MarkdownPlanCodec.time(occurrence.dueMinute)
                    return "• \(occurrence.reminder.title) (\(time)): \(self.reminderQuestion(for: occurrence))"
                }.joined(separator: "\n\n")
                self.aiMessages.append(AIChatMessage(
                    role: .assistant,
                    text: "Unanswered reminders:\n\n\(questions)\n\nAnswer the first one now."
                ))
            } catch {
                self.errorMessage = "Could not load reminders: \(error.localizedDescription)"
            }
        }
    }

    func requestWeightAnalysis() {
        weightAnalysisOffered = false
        let measurements = dailyMetricHistory
            .filter { $0.definitionID == "weight" && !$0.value.isEmpty }
            .sorted { $0.date < $1.date }
            .suffix(30)
            .map { "\($0.date): \($0.value) kg" }
            .joined(separator: ", ")
        let history = measurements.isEmpty ? "No earlier measurements are available." : measurements
        sendAIMessage("Analyze my weight trend against my fixed 75 kg goal. Use these verified ReFocus measurements: \(history). Be concise and distinguish trend evidence from assumptions.")
    }

    private func answerActiveReminder(_ answer: String) {
        guard let occurrence = activeReminder, let worker, !reminderIsSaving else { return }
        aiDraft = ""
        aiMessages.append(AIChatMessage(role: .user, text: answer))
        reminderIsSaving = true
        Task { [weak self] in
            guard let self else { return }
            do {
                var confirmation: String
                switch occurrence.reminder.kind {
                case .weight:
                    guard let weight = Self.weightValue(from: answer) else {
                        self.reminderIsSaving = false
                        self.aiMessages.append(AIChatMessage(role: .assistant, text: "Please answer with your weight as a number in kg, for example `82.4`."))
                        return
                    }
                    let value = Self.compactDecimal(weight)
                    _ = try await worker.setAIFieldValue(
                        definitionID: "weight", value: value, dateText: occurrence.day
                    )
                    try await worker.answerReminder(occurrence, answer: value, at: self.now)
                    if occurrence.day == MarkdownPlanCodec.isoDate(self.now, calendar: WallClock.dhakaCalendar()) {
                        self.dailyFieldValues["weight"] = value
                        if let index = self.dailyMetricHistory.firstIndex(where: {
                            $0.definitionID == "weight" && $0.date == occurrence.day
                        }) {
                            self.dailyMetricHistory[index].value = value
                        } else {
                            self.dailyMetricHistory.append(DailyFieldValue(
                                definitionID: "weight", date: occurrence.day, value: value
                            ))
                        }
                        self.reloadDailyDashboardAnalytics()
                    }
                    self.weightAnalysisOffered = true
                    confirmation = "Saved today’s weight as \(value) kg. Would you like an analysis against your 75 kg goal?"
                case .hairSpray:
                    guard let used = Self.yesNoValue(from: answer) else {
                        self.reminderIsSaving = false
                        self.aiMessages.append(AIChatMessage(role: .assistant, text: "Please answer yes or no so I can update the Daily checkbox."))
                        return
                    }
                    let fieldID = occurrence.reminder.id == "hair-spray-2" ? "hair-spray-2" : "hair-spray-1"
                    let value = used ? StreakStatus.win.rawValue : StreakStatus.fail.rawValue
                    _ = try await worker.setAIFieldValue(
                        definitionID: fieldID, value: value, dateText: occurrence.day
                    )
                    try await worker.answerReminder(occurrence, answer: used ? "Yes" : "No", at: self.now)
                    if occurrence.day == MarkdownPlanCodec.isoDate(self.now, calendar: WallClock.dhakaCalendar()) {
                        self.dailyFieldValues[fieldID] = value
                    }
                    confirmation = used ? "Saved \(occurrence.reminder.title) as completed." : "Saved \(occurrence.reminder.title) as not completed."
                case .cycleReview:
                    if self.cycleReviewFollowUpID == occurrence.id {
                        let entry = try await worker.recordCycleReview(occurrence, answer: answer)
                        try await worker.answerReminder(occurrence, answer: answer, at: self.now)
                        self.cycleReviewFollowUpID = nil
                        confirmation = "Added what you did to `\(entry.task.title)` in its Description."
                        self.reloadVault(force: true)
                    } else if self.cycleReviewTask(for: occurrence) != nil {
                        guard let completed = Self.yesNoValue(from: answer) else {
                            self.reminderIsSaving = false
                            self.aiMessages.append(AIChatMessage(
                                role: .assistant,
                                text: "Please answer yes or no. If the answer is no, I’ll ask what you did instead."
                            ))
                            return
                        }
                        if completed {
                            let entry = try await worker.completeCycleReviewTask(occurrence)
                            try await worker.answerReminder(occurrence, answer: "Yes", at: self.now)
                            confirmation = "Marked `\(entry.task.title)` as completed."
                            self.reloadVault(force: true)
                        } else {
                            self.cycleReviewFollowUpID = occurrence.id
                            self.reminderIsSaving = false
                            self.aiMessages.append(AIChatMessage(
                                role: .assistant,
                                text: "What did you do during this time?"
                            ))
                            return
                        }
                    } else {
                        let entry = try await worker.recordCycleReview(occurrence, answer: answer)
                        try await worker.answerReminder(occurrence, answer: answer, at: self.now)
                        confirmation = "Recorded that cycle as `\(entry.task.title)`."
                        self.reloadVault(force: true)
                    }
                case .standard:
                    try await worker.answerReminder(occurrence, answer: answer, at: self.now)
                    confirmation = "Saved your answer for \(occurrence.reminder.title)."
                }
                let remaining = try await worker.dueReminders(at: self.now)
                self.dueReminders = remaining
                self.activeReminder = remaining.first
                self.reminderIsSaving = false
                self.aiMessages.append(AIChatMessage(role: .assistant, text: confirmation))
                if let next = remaining.first {
                    let time = MarkdownPlanCodec.time(next.dueMinute)
                    self.aiMessages.append(AIChatMessage(
                        role: .assistant,
                        text: "Next reminder (\(time)) — \(next.reminder.question)"
                    ))
                }
            } catch {
                self.reminderIsSaving = false
                self.errorMessage = "Could not save reminder answer: \(error.localizedDescription)"
            }
        }
    }

    private static func weightValue(from text: String) -> Double? {
        let pieces = text.replacingOccurrences(of: ",", with: ".")
            .components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted)
            .filter { !$0.isEmpty }
        return pieces.compactMap(Double.init).first(where: { (30...300).contains($0) })
    }

    func reminderQuestion(for occurrence: ReminderOccurrence) -> String {
        guard occurrence.reminder.kind == .cycleReview else { return occurrence.reminder.question }
        if cycleReviewFollowUpID == occurrence.id { return "What did you do during this time?" }
        if let task = cycleReviewTask(for: occurrence) {
            return "Did you do the task “\(task.title)”?"
        }
        return occurrence.reminder.question
    }

    private func cycleReviewTask(for occurrence: ReminderOccurrence) -> PlanTask? {
        guard occurrence.day == MarkdownPlanCodec.isoDate(now, calendar: WallClock.dhakaCalendar()) else { return nil }
        return CycleReviewResolver.task(in: tasks, at: occurrence.dueMinute)
    }

    private static func compactDecimal(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.2f", value).replacingOccurrences(of: "0$", with: "", options: .regularExpression)
    }

    private static func yesNoValue(from text: String) -> Bool? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value == "n" || value.hasPrefix("no") || value.contains("not yet")
            || value.contains("didn't") || value.contains("did not")
            || value.contains("haven't") || value.contains("have not")
            || value.contains("missed") { return false }
        if value == "y" || value.hasPrefix("yes") || value.hasPrefix("done")
            || value.contains("i did") || value.contains("did it")
            || value.contains("used it") || value.contains("i used")
            || value == "i have" || value.hasPrefix("completed") { return true }
        return nil
    }

    private static func isAffirmative(_ text: String) -> Bool {
        yesNoValue(from: text) == true
    }

    private static func isNegative(_ text: String) -> Bool {
        yesNoValue(from: text) == false
    }

    private func finishAIMessage(id: UUID, status: String = "Ready") {
        let usage = aiMessages.first(where: { $0.id == id })?.tokenUsage ?? .zero
        if let index = aiMessages.firstIndex(where: { $0.id == id }) {
            aiMessages[index].isStreaming = false
        }
        aiIsResponding = false
        aiStatus = status
        aiContextWasLoadedForRequest = false
        aiResponseTask = nil
        if usage.totalTokens > 0, let worker {
            let usageDate = now
            Task { [weak self] in
                guard let self else { return }
                if let daily = try? await worker.recordAIUsage(promptID: id, on: usageDate, usage: usage) {
                    self.aiDailyUsage = daily
                }
            }
        }
    }

    private func applyAIEvent(_ event: AIStreamEvent, messageID: UUID) {
        guard let index = aiMessages.firstIndex(where: { $0.id == messageID }) else { return }
        switch event {
        case .outputDelta(let delta):
            aiMessages[index].text += delta
            aiStatus = "Writing"
        case .reasoningDelta(let delta):
            aiMessages[index].reasoningSummary += delta
            aiStatus = "Thinking"
        case .toolStarted(let name):
            aiMessages[index].toolActivity.append("Running \(name)…")
            aiStatus = "Updating ReFocus"
        case .toolFinished(let name):
            if let activityIndex = aiMessages[index].toolActivity.lastIndex(where: { $0 == "Running \(name)…" }) {
                aiMessages[index].toolActivity[activityIndex] = "Completed \(name)"
            }
        case .usage(let usage):
            aiMessages[index].tokenUsage = aiMessages[index].tokenUsage + usage
        }
    }

    private func performAITool(name: String, arguments: Data, userPrompt: String) async throws -> String {
        guard let worker else { throw PersistenceError.missingPlan("vault") }
        let decoder = JSONDecoder()
        switch name {
        case "get_refocus_context":
            let object = (try? JSONSerialization.jsonObject(with: arguments) as? [String: Any]) ?? [:]
            let date = try aiDate(from: object["date"] as? String)
            let result = try await worker.loadAIContext(on: date)
            rememberAIRelevantDates([date])
            aiContextWasLoadedForRequest = true
            return result
        case "create_task":
            guard aiContextWasLoadedForRequest else { return aiMissingFreshContextResult() }
            try await refreshAIContextBeforeMutation(using: worker)
            let result = try await worker.createAITask(
                decoder.decode(AICreateTaskArguments.self, from: arguments),
                prompt: userPrompt
            )
            rememberAIResult(result)
            try await refreshAITaskSurfaces(on: result.affectedDates, using: worker)
            return aiTaskResult(result, action: result.interpretation == nil ? "created" : "created_or_merged")
        case "update_task":
            guard aiContextWasLoadedForRequest else { return aiMissingFreshContextResult() }
            try await refreshAIContextBeforeMutation(using: worker)
            let result = try await worker.updateAITask(
                decoder.decode(AIUpdateTaskArguments.self, from: arguments),
                prompt: userPrompt
            )
            rememberAIResult(result)
            try await refreshAITaskSurfaces(on: result.affectedDates, using: worker)
            return aiTaskResult(result, action: "updated")
        case "append_task_description":
            guard aiContextWasLoadedForRequest else { return aiMissingFreshContextResult() }
            try await refreshAIContextBeforeMutation(using: worker)
            let object = try JSONSerialization.jsonObject(with: arguments) as? [String: Any]
            guard let taskID = object?["task_id"] as? String, let text = object?["text"] as? String else {
                throw OpenAIChatError.api("append_task_description requires task_id and text")
            }
            let entry = try await worker.appendAITaskDescription(taskID: taskID, text: text)
            let result = AITaskWriteResult(entry: entry)
            rememberAIResult(result)
            try await refreshAITaskSurfaces(on: [entry.date], using: worker)
            return aiTaskResult(result, action: "description_appended")
        case "reschedule_task":
            guard aiContextWasLoadedForRequest else { return aiMissingFreshContextResult() }
            try await refreshAIContextBeforeMutation(using: worker)
            let result = try await worker.rescheduleAITask(
                decoder.decode(AIRescheduleTaskArguments.self, from: arguments),
                prompt: userPrompt
            )
            rememberAIResult(result)
            try await refreshAITaskSurfaces(on: result.affectedDates, using: worker)
            return aiTaskResult(result, action: "rescheduled")
        case "delete_task":
            guard aiContextWasLoadedForRequest else { return aiMissingFreshContextResult() }
            let lower = userPrompt.lowercased()
            guard ["delete", "remove", "cancel"].contains(where: lower.contains) else {
                return "{\"ok\":false,\"error\":\"Deletion requires an explicit delete, remove, or cancel instruction in the current prompt.\"}"
            }
            try await refreshAIContextBeforeMutation(using: worker)
            let object = try JSONSerialization.jsonObject(with: arguments) as? [String: Any]
            guard let rawID = object?["task_id"] as? String, let id = UUID(uuidString: rawID) else {
                throw OpenAIChatError.api("delete_task requires a valid task_id")
            }
            let deletedDate = try await worker.deleteAITaskAndVerify(id)
            rememberAIRelevantDates([deletedDate])
            try await refreshAITaskSurfaces(on: [deletedDate], using: worker)
            return aiJSON([
                "ok": true, "verified": true, "action": "deleted",
                "task_id": id.uuidString.lowercased(),
            ])
        case "set_daily_metric":
            guard aiContextWasLoadedForRequest else { return aiMissingFreshContextResult() }
            try await refreshAIContextBeforeMutation(using: worker)
            let object = try JSONSerialization.jsonObject(with: arguments) as? [String: Any]
            guard let date = object?["date"] as? String,
                  let fieldID = object?["field_id"] as? String,
                  let value = object?["value"] as? String else {
                throw OpenAIChatError.api("set_daily_metric requires date, field_id, and value")
            }
            let verified = try await worker.setAIFieldValue(definitionID: fieldID, value: value, dateText: date)
            if verified.date == MarkdownPlanCodec.isoDate(now, calendar: WallClock.dhakaCalendar()) {
                dailyFieldValues[verified.definitionID] = verified.value
                reloadStreakSummaries()
                reloadDailyDashboardAnalytics()
            }
            return aiJSON([
                "ok": true, "verified": true, "action": "daily_field_updated",
                "field_id": verified.definitionID, "date": verified.date, "value": verified.value,
            ])
        case "update_ai_preferences":
            let lower = userPrompt.lowercased()
            guard ["how i work", "preference", "remember", "from now on", "always", "manual", "document"]
                .contains(where: lower.contains) else {
                return aiJSON(["ok": false, "verified": false, "error": "Updating How I Work requires an explicit preference or document instruction in the current prompt."])
            }
            let object = try JSONSerialization.jsonObject(with: arguments) as? [String: Any]
            guard let document = object?["document"] as? String else {
                throw OpenAIChatError.api("update_ai_preferences requires document")
            }
            let saved = try await worker.saveAIPreferences(document)
            aiPreferencesDraft = saved
            aiPreferencesStatus = "Updated by ReFocus AI"
            return aiJSON(["ok": true, "verified": true, "action": "ai_preferences_updated"])
        default:
            throw OpenAIChatError.api("Unknown ReFocus tool: \(name)")
        }
    }

    private func aiTaskResult(_ write: AITaskWriteResult, action: String) -> String {
        let entry = write.entry
        let date = MarkdownPlanCodec.isoDate(entry.date, calendar: WallClock.dhakaCalendar())
        let time = entry.task.hasScheduledTime ? MarkdownPlanCodec.time(entry.task.startMinute) : "untimed"
        var result: [String: Any] = [
            "ok": true, "verified": true, "action": action,
            "task_id": entry.id.uuidString.lowercased(), "title": entry.task.title,
            "date": date, "time": time, "cycles": entry.task.cycles,
        ]
        if let interpretation = write.interpretation { result["interpretation"] = interpretation }
        if !write.displacementReceipts.isEmpty { result["displaced"] = write.displacementReceipts }
        if !write.unscheduledTitles.isEmpty { result["unscheduled"] = write.unscheduledTitles }
        return aiJSON(result)
    }

    private func rememberAIResult(_ result: AITaskWriteResult) {
        rememberAIRelevantDates(result.affectedDates)
        for receipt in result.displacementReceipts where !aiDisplacementReceipts.contains(receipt) {
            aiDisplacementReceipts.append(receipt)
        }
    }

    private func rememberAIRelevantDates(_ dates: [Date]) {
        let calendar = WallClock.dhakaCalendar()
        for date in dates where !aiRelevantDates.contains(where: { calendar.isDate($0, inSameDayAs: date) }) {
            aiRelevantDates.append(date)
        }
    }

    private func appendAIVerifiedScheduleFooter(
        messageID: UUID, displacementReceipts: [String], unscheduled: [String]
    ) {
        guard !displacementReceipts.isEmpty || !unscheduled.isEmpty,
              let index = aiMessages.firstIndex(where: { $0.id == messageID }) else { return }
        var sections: [String] = []
        if !displacementReceipts.isEmpty {
            sections.append("Moved by your requested times:\n" + displacementReceipts.map { "• \($0)" }.joined(separator: "\n"))
        }
        if !unscheduled.isEmpty {
            sections.append("Unscheduled — please assign times:\n" + unscheduled.map { "• \($0)" }.joined(separator: "\n"))
        }
        aiMessages[index].text += (aiMessages[index].text.isEmpty ? "" : "\n\n") + sections.joined(separator: "\n\n")
    }

    private func aiMissingFreshContextResult() -> String {
        aiJSON(["ok": false, "verified": false, "error": "Read fresh ReFocus context before mutating records."])
    }

    private func refreshAIContextBeforeMutation(using worker: VaultWorker) async throws {
        // Enforce freshness in code instead of relying only on model behavior.
        // This runs for every individual write, including consecutive tool
        // calls in one response, so a prior mutation cannot leave stale state.
        try await worker.refreshAIWriteContext(on: now)
        aiContextWasLoadedForRequest = true
    }

    private func refreshAITaskSurfaces(on dates: [Date], using worker: VaultWorker) async throws {
        let calendar = WallClock.dhakaCalendar()
        let today = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
        var refreshAgenda = false
        let uniqueDates = dates.reduce(into: [Date]()) { unique, date in
            if !unique.contains(where: { calendar.isDate($0, inSameDayAs: date) }) {
                unique.append(date)
            }
        }

        for date in uniqueDates {
            if calendar.isDate(date, inSameDayAs: today) {
                let plan = try await worker.loadToday(date: date)
                let normalized = withRecurringFixedTasks(plan.tasks, addMissing: false)
                baselineTasks = normalized
                tasks = normalized
                hasPersistedToday = true
                initialSegments = plan.initialSegments
                planIsDirty = false
                refreshPlanningState(at: now)
                validationIssues = currentValidation(tasks)
                let committed = hasInitialPlan && blockingIssues(in: validationIssues).isEmpty
                planMessage = committed ? "Today is planned." : "Today plan is incomplete."
                isArmed = committed
                isEditingPlan = !committed || userRequestedEditing
                collapseNewTasks()
                tick(at: now)
            } else if calendar.isDate(date, inSameDayAs: tomorrow) {
                let plan = try await worker.loadTomorrow(date: date)
                let normalized = withRecurringFixedTasks(plan.tasks, addMissing: false)
                tomorrowBaselineTasks = normalized
                tomorrowTasks = normalized
                tomorrowIsDirty = false
                tomorrowValidationIssues = validateTomorrow(normalized)
            } else {
                refreshAgenda = true
            }
        }

        if refreshAgenda || uniqueDates.count > 1 {
            agendaTasks = try await worker.loadAgenda(asOf: now).sorted(by: agendaSort)
        }
    }

    private func aiJSON(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
            return "{\"ok\":false,\"verified\":false,\"error\":\"Could not encode tool result.\"}"
        }
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    private func aiDate(from value: String?) throws -> Date {
        guard let value, !value.isEmpty else { return now }
        let parts = value.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let date = WallClock.dhakaCalendar().date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        else { throw OpenAIChatError.api("Date must use YYYY-MM-DD") }
        return date
    }

    private func aiInstructions(context: AIRequestContext) -> String {
        return """
        You are ReFocus AI, the concise planning assistant inside the native app.

        Persistent policy (the only work-preference document):
        \(context.preferences)

        The final JSON below is fresh Asia/Dhaka SQLite context and overrides older chat. Use its current/next cycle and task IDs. Exact user-supplied times are authoritative: tools move conflicting work to Unscheduled, and an explicit override/overwrite may replace Rest. Call get_refocus_context only for another date, Agenda, or missing Daily fields. Never report a write unless its tool returns ok=true and verified=true. The app appends verified moved/Unscheduled receipts, so do not duplicate them. Keep the answer brief; do not expose private chain-of-thought.

        Live context:
        \(context.liveContext)
        """
    }

    var currentTask: PlanTask? {
        let minute = clock.minuteOfDay(for: snapshot.cycleStart)
        return executionTasks.first(where: { $0.hasScheduledTime && $0.contains(minuteOfDay: minute) })
    }

    var snapshot: ClockSnapshot { clockDisplay.snapshot }

    var tomorrowDate: Date {
        WallClock.dhakaCalendar().date(byAdding: .day, value: 1, to: WallClock.dhakaCalendar().startOfDay(for: now)) ?? now
    }

    var canUndoTaskChange: Bool { taskUndoManager.canUndo }
    var canRedoTaskChange: Bool { taskUndoManager.canRedo }

    func undoTaskChange() {
        guard taskUndoManager.canUndo else { return }
        taskUndoManager.undo()
        taskUndoRevision &+= 1
    }

    func redoTaskChange() {
        guard taskUndoManager.canRedo else { return }
        taskUndoManager.redo()
        taskUndoRevision &+= 1
    }

    var executionTask: PlanTask? {
        if let currentTask { return currentTask }
        guard isArmed else { return nil }
        return executionTasks.first(where: {
            $0.hasScheduledTime && !$0.isComplete
                && $0.priority.caseInsensitiveCompare("Do/Die") == .orderedSame
        })
    }

    var currentTaskTitle: String {
        executionTask?.title ?? (isArmed ? "Solve five harder problems" : "No active task")
    }

    var activeRestTask: PlanTask? {
        let minute = clock.minuteOfDay(for: now)
        if let scheduled = executionTasks.first(where: {
            $0.isRoutineBlock
                && $0.predefinedKind == .rest
                && FixedPlanTasks.isAllowedScheduledRest(start: $0.startMinute, end: $0.endMinute)
                && $0.contains(minuteOfDay: minute)
        }) { return scheduled }
        return nil
    }

    var countdownText: String {
        String(format: "%02d:%02d", snapshot.secondsRemaining / 60, snapshot.secondsRemaining % 60)
    }

    var phaseTitle: String {
        snapshot.phase == .focus ? "FOCUS" : "SCREEN BREAK"
    }

    /// The visible schedule block includes the 00:00–06:00 midnight section,
    /// while `activeSegment` remains the planning-gate segment used for the
    /// morning quota once the planning window opens.
    var activeScheduleBlockTitle: String {
        clock.minuteOfDay(for: now) < PlanningSegment.morning.startMinute
            ? "Midnight Block"
            : activeSegment.title
    }

    var hasInitialPlan: Bool { initialSegments.contains(activeSegment) }

    var plannedCycles: Int {
        tasks.reduce(0) { $0 + $1.planningCycles(in: activeSegment) }
    }

    var cycleSummaryText: String {
        if requiredCycleMinimum == 0 {
            let hasExceptionWork = validator.hasRemainingPlannedWork(
                in: activeSegment, at: now, tasks: tasks
            )
            if hasExceptionWork { return "\(activeSegment.title) · save required" }
            return "\(activeSegment.title) · no work cycles available"
        }
        return "\(activeSegment.title) · \(plannedCycles) planned · \(requiredCycleMinimum) required now"
    }

    var planIsCurrent: Bool { planMessage == "Today is planned." || !tasks.isEmpty }

    var isPlanReady: Bool {
        blockingIssues(in: currentValidation(tasks)).isEmpty
    }

    var isPlanCommitted: Bool {
        hasPersistedToday && hasInitialPlan && blockingIssues(in: currentValidation(baselineTasks)).isEmpty
    }

    /// A block with no remaining compliant focus slots does not need to keep
    /// the whole app behind the planning gate when there is no future work in
    /// that block. The next planning block will be evaluated normally when
    /// the live clock reaches it. Any other current/future validation error
    /// still keeps the gate in place.
    var isPlanningGateRequired: Bool {
        guard noPlanBlockEnabled else { return false }
        guard !isPlanCommitted else { return false }
        guard requiredCycleMinimum == 0,
              !validator.hasRemainingPlannedWork(in: activeSegment, at: now, tasks: tasks) else {
            return true
        }
        return blockingIssues(in: currentValidation(tasks)).contains { issue in
            if case .noAvailableCycles = issue { return false }
            return true
        }
    }

    var executionTasks: [PlanTask] {
        planIsDirty && hasPersistedToday ? baselineTasks : tasks
    }

    var executionCycleSummaryText: String {
        let cycles = executionTasks.reduce(0) { $0 + $1.planningCycles(in: activeSegment) }
        return "\(activeSegment.title) · \(cycles) planned · \(requiredCycleMinimum) required now"
    }

    var agendaValidationIssues: [PlanValidationIssue] {
        let groups = Dictionary(grouping: agendaTasks) { WallClock.dhakaCalendar().startOfDay(for: $0.date) }
        return groups.flatMap { date, entries in
            validator.validate(
                tasks: entries.map(\.task),
                profile: resolver.profile(for: date),
                minimumCycles: 0,
                requireFixedTasks: false,
                requireTaskDetails: false,
                scheduledDate: date,
                now: now
            )
        }
    }

    var tomorrowIsReady: Bool {
        tomorrowValidationIssues.allSatisfy { $0.severity == .warning }
    }

    var tomorrowCycleSummary: String {
        PlanningSegment.preplannedCases.map { segment in
            "\(segment.title.replacingOccurrences(of: " Block", with: "")) \(tomorrowTasks.reduce(0) { $0 + $1.planningCycles(in: segment) })/\(tomorrowRequiredCycles(segment, tasks: tomorrowTasks))"
        }.joined(separator: " · ")
    }

    var planGateMessage: String {
        if isPlanCommitted { return "Today is ready." }
        if isPlanReady { return "Save Today to unlock focused work." }
        let hasExceptionWork = validator.hasRemainingPlannedWork(
            in: activeSegment, at: now, tasks: tasks
        )
        if requiredCycleMinimum == 0 && !hasExceptionWork {
            return "No work cycles remain in the \(activeSegment.title.lowercased()). Work stays locked until the next planning block."
        }
        if requiredCycleMinimum == 0 {
            return "Fix the plan warnings before focused work begins, then save Today."
        }
        return "Plan the \(activeSegment.title.lowercased()) before focused work begins: \(requiredCycleMinimum) available work cycles."
    }

    func startNow() {
        guard isPlanCommitted || !isPlanningGateRequired else {
            errorMessage = planGateMessage
            return
        }
        isArmed = true
        tick()
    }

    func stopWork() {
        guard overlayController.mode != .planningGate else {
            errorMessage = planGateMessage
            return
        }
        isArmed = false
        if isBreakVisible {
            finalizeCurrentCheckIn()
            overlayController.hide()
            isBreakVisible = false
        }
    }

    func takeOverlayBreak(minutes: Int) {
        let nextScreenBreakAt = snapshot.phase == .focus && snapshot.phaseEnd > now
            ? snapshot.phaseEnd
            : nil
        overlayPauseUntil = TemporaryBreakPolicy.end(
            startedAt: now,
            minutes: minutes,
            nextScreenBreakAt: nextScreenBreakAt
        )
        overlayController.hide()
        isBreakVisible = false
    }

    func takeOneMinuteOverlayBreak() {
        takeOverlayBreak(minutes: 1)
    }

    var unplannedWorkBlocksRemaining: Int {
        max(0, UnplannedWorkAllowance.maximumBlocks - unplannedWorkBlocksUsed)
    }

    func startUnplannedWorkBlock() {
        guard isPlanningGateRequired, !isPlanCommitted,
              unplannedWorkBlocksRemaining > 0,
              !isStartingUnplannedWorkBlock,
              let worker else { return }
        let startedAt = now
        let releaseID = UUID().uuidString.lowercased()
        let quotaKey = Self.unplannedWorkQuotaKey(at: startedAt)
        isStartingUnplannedWorkBlock = true
        Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await worker.recordUnplannedWorkRelease(id: releaseID, at: startedAt)
                self.isStartingUnplannedWorkBlock = false
                if self.unplannedWorkQuotaKey == quotaKey {
                    self.unplannedWorkBlocksUsed = result.used
                }
                guard result.granted else {
                    self.errorMessage = "The two unplanned work blocks for this six-hour block have already been used."
                    return
                }
                let releaseEnd = startedAt.addingTimeInterval(UnplannedWorkAllowance.durationSeconds)
                guard Date() < releaseEnd else { return }
                self.overlayPauseUntil = releaseEnd
                self.isArmed = true
                self.overlayController.hide()
                self.isBreakVisible = false
            } catch {
                self.isStartingUnplannedWorkBlock = false
                self.errorMessage = "Could not start unplanned work: \(error.localizedDescription)"
            }
        }
    }

    var screenBreakSkipsRemaining: Int { max(0, 3 - screenBreakSkipsUsed) }

    func submitScreenBreakIntention(_ answer: String) {
        let date = Date()
        guard overlayController.mode == .screenBreak,
              var gate = screenBreakGate, gate.answer(answer, at: date) else { return }
        // An overdue answer entered during a new break covers that window too.
        // Otherwise the next tick would immediately ask the same question again.
        let clockAtAnswer = clock.snapshot(at: date)
        if clockAtAnswer.phase == .screenBreak {
            lastScreenBreakCycleStart = clockAtAnswer.cycleStart
        }
        screenBreakGate = gate
        tick(at: date)
    }

    func finishOverdueScreenBreak() {
        let date = Date()
        guard let gate = screenBreakGate, gate.dismissAt != nil, date >= gate.scheduledEnd else { return }
        closeScreenBreak()
        tick(at: date)
    }

    private func closeScreenBreak() {
        finalizeCurrentCheckIn()
        screenBreakGate = nil
        if overlayController.mode == .screenBreak {
            overlayController.hide()
            isBreakVisible = false
        }
    }

    func skipCurrentScreenBreak() {
        let skippedAt = Date()
        guard let gate = screenBreakGate, gate.dismissAt != nil,
              skippedAt < gate.scheduledEnd, screenBreakSkipsUsed < 3,
              let worker else { return }
        let breakID = sessionID(for: gate.cycleStart)
        let quotaKey = Self.unplannedWorkQuotaKey(at: skippedAt)
        let pauseEnd = gate.scheduledEnd
        overlayPauseUntil = pauseEnd
        if var checkIn = currentCheckIn {
            checkIn.outcome = .interrupted
            checkIn.emergencyReason = "Screen break skipped"
            currentCheckIn = checkIn
            saveCurrentCheckIn()
        }
        overlayController.hide()
        isBreakVisible = false
        Task { [weak self] in
            do {
                let count = try await worker.recordScreenBreakSkip(id: breakID, at: skippedAt)
                guard let self, self.unplannedWorkQuotaKey == quotaKey else { return }
                self.screenBreakSkipsUsed = count
            } catch {
                if self?.overlayPauseUntil == pauseEnd { self?.overlayPauseUntil = nil }
                self?.errorMessage = "Could not skip this screen break: \(error.localizedDescription)"
                self?.tick()
            }
        }
    }

    func reloadVault(force: Bool = false, preservingLocalEdits: Bool = false) {
        guard let worker else { return }
        if planIsDirty && !force && !preservingLocalEdits {
            planMessage = "External changes detected — reload or save to resolve."
            return
        }
        if !preservingLocalEdits {
            taskUndoManager.removeAllActions()
            taskUndoRevision &+= 1
        }
        let localToday = tasks
        let localTodayBaseline = baselineTasks
        let hadTodayEdits = planIsDirty
        let localTomorrow = tomorrowTasks
        let localTomorrowBaseline = tomorrowBaselineTasks
        let hadTomorrowEdits = tomorrowIsDirty
        let date = now
        let loadQuotaKey = Self.unplannedWorkQuotaKey(at: date)
        reloadGeneration &+= 1
        let generation = reloadGeneration
        Task { [weak self] in
            guard let self else { return }
            let planResult: Result<TodayPlan, Error>
            do { planResult = .success(try await worker.loadToday(date: date)) }
            catch { planResult = .failure(error) }
            let streakResult: Result<[StreakDefinition], Error>
            do { streakResult = .success(try await worker.loadStreakDefinitions()) }
            catch { streakResult = .failure(error) }
            let agendaResult = (try? await worker.loadAgenda(asOf: date)) ?? []
            let fieldDefinitions = (try? await worker.loadDailyFieldDefinitions()) ?? []
            let fieldValues = (try? await worker.loadDailyFieldValues(for: date)) ?? []
            let reminderDefinitions = (try? await worker.loadReminders()) ?? []
            let skipCount = (try? await worker.screenBreakSkipCount(on: date)) ?? 0
            let unplannedWorkCount = (try? await worker.unplannedWorkReleaseCount(at: date)) ?? 0
            let activeUnplannedWorkEnd = try? await worker.activeUnplannedWorkReleaseEnd(at: date)
            let templatesResult = (try? await worker.loadTemplates()) ?? []
            let nextDate = WallClock.dhakaCalendar().date(byAdding: .day, value: 1, to: date) ?? date
            let tomorrowResult = try? await worker.loadTomorrow(date: nextDate)

            // A long-lived app can cross midnight while this work is in
            // flight. Only the newest reload may publish its result; without
            // this guard, yesterday's slower load could overwrite today's
            // plan after today's load had already completed.
            guard self.reloadGeneration == generation else { return }

            self.dayProfile = self.resolver.profile(for: date)
            self.activeSegment = self.validator.segment(at: date)
            switch planResult {
            case .success(let plan):
                self.hasPersistedToday = true
                self.initialSegments = plan.initialSegments
                let normalized = self.withRecurringFixedTasks(plan.tasks, addMissing: false)
                self.baselineTasks = normalized
                self.tasks = preservingLocalEdits && hadTodayEdits
                    ? self.mergeRemoteTasks(current: localToday, baseline: localTodayBaseline, remote: normalized)
                    : normalized
                self.refreshPlanningState(at: date)
                // Fixed routine tasks are deterministic parts of the saved
                // plan even when an older/local sync record omitted their task
                // rows. Validate execution against the same normalized plan
                // shown by the cycle counter so a green 3/3 cannot remain
                // trapped behind the planning overlay.
                let issues = self.currentValidation(self.tasks)
                self.validationIssues = issues
                let blockers = self.blockingIssues(in: issues)
                let committed = self.hasInitialPlan && blockers.isEmpty
                self.planMessage = committed ? "Today is planned." : "Today plan is incomplete."
                self.isArmed = committed
                self.planIsDirty = self.tasks != self.baselineTasks
                // A valid predefined-only plan remains locked until this
                // segment is explicitly saved and receives its Initial snapshot.
                self.isEditingPlan = !committed || self.planIsDirty || self.userRequestedEditing
            case .failure:
                self.hasPersistedToday = false
                self.initialSegments = []
                self.tasks = FixedPlanTasks.daily()
                self.baselineTasks = []
                self.refreshPlanningState(at: date)
                self.validationIssues = self.currentValidation(self.tasks)
                self.planMessage = "Today has not been planned."
                self.isArmed = false
                self.planIsDirty = true
                self.isEditingPlan = true
            }
            self.agendaTasks = agendaResult.sorted(by: self.agendaSort)
            self.taskTemplates = templatesResult
            let scheduledTomorrow = agendaResult.filter {
                WallClock.dhakaCalendar().isDate($0.date, inSameDayAs: nextDate)
            }.map(\.task)
            var tomorrowBase = tomorrowResult?.tasks ?? []
            let existingTomorrowIDs = Set(tomorrowBase.map(\.id))
            tomorrowBase.append(contentsOf: scheduledTomorrow.filter { !existingTomorrowIDs.contains($0.id) })
            let preparedTomorrow = self.withRecurringFixedTasks(tomorrowBase, addMissing: tomorrowResult == nil)
            self.tomorrowBaselineTasks = preparedTomorrow
            self.tomorrowTasks = preservingLocalEdits && hadTomorrowEdits
                ? self.mergeRemoteTasks(current: localTomorrow, baseline: localTomorrowBaseline, remote: preparedTomorrow)
                : preparedTomorrow
            self.tomorrowIsDirty = self.tomorrowTasks != self.tomorrowBaselineTasks
            self.tomorrowValidationIssues = self.validateTomorrow(preparedTomorrow)
            self.collapseNewTasks()
            switch streakResult {
            case .success(let definitions): self.streakDefinitions = definitions
            case .failure: self.streakDefinitions = VaultRepository.defaultStreaks
            }
            self.dailyFieldDefinitions = fieldDefinitions
            self.dailyFieldValues = Dictionary(uniqueKeysWithValues: fieldValues.map { ($0.definitionID, $0.value) })
            self.reminders = reminderDefinitions
            let currentQuotaKey = Self.unplannedWorkQuotaKey(at: self.now)
            self.unplannedWorkQuotaKey = currentQuotaKey
            if currentQuotaKey == loadQuotaKey {
                self.screenBreakSkipsUsed = skipCount
            } else {
                self.screenBreakSkipsUsed = 0
                self.refreshScreenBreakSkipUsage(at: self.now, quotaKey: currentQuotaKey)
            }
            self.unplannedWorkBlocksUsed = unplannedWorkCount
            if let activeUnplannedWorkEnd, activeUnplannedWorkEnd > self.now {
                self.overlayPauseUntil = max(self.overlayPauseUntil ?? .distantPast, activeUnplannedWorkEnd)
            }
            self.reloadStreakSummaries()
            self.reloadDailyDashboardAnalytics()
            self.refreshDueReminders()
            // A reload may have started while the planning gate was visible.
            // Re-evaluate the live gate after the saved plan is published so a
            // stale overlay cannot remain over a plan that is now committed.
            self.tick(at: self.now)
        }
    }

    private func compactAIHistory() -> [AIChatMessage] {
        let completed = aiMessages.filter { !$0.isStreaming && !$0.text.isEmpty }
        let recent = completed.suffix(4)
        let perMessageLimit = 1_000
        var remaining = 3_000
        var compacted: [AIChatMessage] = []

        for message in recent {
            guard remaining > 0 else { break }
            let limit = min(perMessageLimit, remaining)
            let clipped = String(message.text.prefix(limit))
            guard !clipped.isEmpty else { continue }
            let text = clipped.count < message.text.count ? clipped + "\n[older text omitted]" : clipped
            compacted.append(AIChatMessage(id: message.id, role: message.role, text: text))
            remaining -= min(message.text.count, limit)
        }
        return compacted
    }

    func saveAIPreferences() {
        guard let worker else { return }
        let document = aiPreferencesDraft
        aiPreferencesStatus = "Saving…"
        Task { [weak self] in
            guard let self else { return }
            do {
                self.aiPreferencesDraft = try await worker.saveAIPreferences(document)
                self.aiPreferencesStatus = "Saved locally"
            } catch {
                self.aiPreferencesStatus = "Could not save"
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func savePlan() {
        guard let worker, !isSavingPlan else { return }
        // Yellow routine conflicts are an explicit per-day override. Saving
        // acknowledges them and records that choice in Markdown.
        let warningTaskIDs = Set(validationIssues.compactMap { issue -> UUID? in
            if case .routineConflict(let id, _, _, _, _) = issue { return id }
            return nil
        })
        if !warningTaskIDs.isEmpty {
            for index in tasks.indices where warningTaskIDs.contains(tasks[index].id) {
                tasks[index].routineOverride = true
            }
        }
        tasks.sort { $0.startMinute < $1.startMinute }
        let date = now
        let profile = dayProfile
        let segment = activeSegment
        let planTasks = tasks
        let expectedTasks = baselineTasks
        let issues = currentValidation(tasks)
        validationIssues = issues
        guard blockingIssues(in: issues).isEmpty else {
            errorMessage = planGateMessage
            return
        }
        isSavingPlan = true
        Task { [weak self] in
            guard let self else { return }
            do {
                try await worker.saveToday(
                    date: date,
                    tasks: planTasks,
                    profile: profile.kind,
                    segment: segment,
                    expectedTasks: expectedTasks
                )
            } catch {
                self.isSavingPlan = false
                self.planMessage = "Plan was not saved."
                self.errorMessage = "Could not save Today: \(error.localizedDescription)"
                return
            }

            // The plan file is the source of truth. Commit and unlock as soon
            // as that primary write succeeds; a secondary streak-log failure
            // must never make a successfully saved plan look unsaved.
            self.baselineTasks = planTasks
            self.hasPersistedToday = true
            self.initialSegments.insert(segment)
            self.planIsDirty = false
            self.planMessage = "Today is planned."
            self.isArmed = true
            self.isSavingPlan = false
            self.isEditingPlan = false
            self.userRequestedEditing = false
            self.tick()

            do {
                try await worker.updatePlanMinimum(
                    date: date,
                    completed: !issues.contains(where: {
                        if case .insufficientCycles = $0 { return true }
                        return false
                    })
                )
            } catch {
                self.errorMessage = "Today was saved, but its plan streak could not be updated: \(error.localizedDescription)"
            }
        }
    }

    func addTomorrowTask() {
        addTomorrowTask(in: nil)
    }

    func addTomorrowTask(in segment: PlanningSegment?) {
        let nextStart: Int
        if let segment {
            guard let slot = validator.firstUnusedSlot(
                in: tomorrowTasks, startingAt: segment.startMinute, before: segment.endMinute
            ) else {
                errorMessage = "No unused half-hour slot remains in the \(displayName(for: segment))."
                return
            }
            nextStart = slot
        } else {
            nextStart = PlanningSegment.morning.startMinute
        }
        let task = PlanTask(
            title: "New task", startMinute: nextStart, cycles: 1, mvp: "",
            coreTasks: segment == nil ? [] : [CoreTask(title: ""), CoreTask(title: ""), CoreTask(title: "")],
            quickCapture: segment == nil,
            timeAssigned: segment != nil
        )
        registerTaskUndo(actionName: "Add Task", persistence: .none)
        tomorrowTasks.append(task)
        registerNewTask(task.id)
        markTomorrowDirty()
    }

    func addTomorrowTask(startingAt start: Int, before end: Int) {
        guard let slot = validator.firstUnusedSlot(in: tomorrowTasks, startingAt: start, before: end) else {
            errorMessage = "No unused half-hour slot remains in this time range."
            return
        }
        let task = PlanTask(
            title: "New task", startMinute: slot, cycles: 1, mvp: "",
            coreTasks: [CoreTask(title: ""), CoreTask(title: ""), CoreTask(title: "")],
            quickCapture: false, timeAssigned: true
        )
        registerTaskUndo(actionName: "Add Task", persistence: .none)
        tomorrowTasks.append(task)
        registerNewTask(task.id)
        markTomorrowDirty()
    }

    func saveTaskAsTemplate(_ task: PlanTask) {
        guard let worker else { return }
        var template = task
        template.isComplete = false
        template.coreTasks = template.coreTasks.map { CoreTask(title: $0.title) }
        template.fixedRole = nil
        template.routineOverride = false
        if let index = taskTemplates.firstIndex(where: { $0.title.caseInsensitiveCompare(template.title) == .orderedSame }) {
            taskTemplates[index] = template
        } else {
            taskTemplates.append(template)
        }
        let saved = taskTemplates
        Task { [weak self] in
            do { try await worker.saveTemplates(saved) }
            catch { self?.errorMessage = "Could not save task template: \(error.localizedDescription)" }
        }
    }

    func addTemplateToToday(_ template: PlanTask) {
        let task = freshCopy(of: template)
        registerTaskUndo(actionName: "Add Task", persistence: .none)
        tasks.append(task)
        registerNewTask(task.id)
        markPlanDirty()
    }

    func addTemplateToTomorrow(_ template: PlanTask) {
        let task = freshCopy(of: template)
        registerTaskUndo(actionName: "Add Task", persistence: .none)
        tomorrowTasks.append(task)
        registerNewTask(task.id)
        markTomorrowDirty()
    }

    func removeTomorrowTask(id: UUID, autosave: Bool = false) {
        guard tomorrowTasks.contains(where: { $0.id == id }) else { return }
        registerTaskUndo(actionName: "Delete Task", persistence: autosave ? .tomorrowAgenda : .none)
        tomorrowTasks.removeAll { $0.id == id }
        markTomorrowDirty()
        if autosave { scheduleAgendaTomorrowAutosave() }
    }

    func toggleTomorrowTaskCompletion(_ taskID: UUID) {
        guard let index = tomorrowTasks.firstIndex(where: { $0.id == taskID }) else { return }
        registerTaskUndo(actionName: "Toggle Task Completion", persistence: .tomorrowAgenda)
        tomorrowTasks[index].isComplete.toggle()
        markTomorrowDirty()
        scheduleAgendaTomorrowAutosave()
    }

    func normalizeTomorrowSubtasks(for id: UUID) {
        guard let index = tomorrowTasks.firstIndex(where: { $0.id == id }) else { return }
        while tomorrowTasks[index].coreTasks.count < 3 { tomorrowTasks[index].coreTasks.append(CoreTask(title: "")) }
        markTomorrowDirty()
    }

    func addTomorrowSubtask(to id: UUID) {
        guard let index = tomorrowTasks.firstIndex(where: { $0.id == id }) else { return }
        registerTaskUndo(actionName: "Add Subtask", persistence: .none)
        tomorrowTasks[index].coreTasks.append(CoreTask(title: ""))
        markTomorrowDirty()
    }

    func removeTomorrowSubtask(taskID: UUID, subtaskID: UUID) {
        guard let index = tomorrowTasks.firstIndex(where: { $0.id == taskID }) else { return }
        let minimum = tomorrowTasks[index].quickCapture == true ? 0 : 3
        guard tomorrowTasks[index].coreTasks.count > minimum else { return }
        registerTaskUndo(actionName: "Delete Subtask", persistence: .none)
        tomorrowTasks[index].coreTasks.removeAll { $0.id == subtaskID }
        markTomorrowDirty()
    }

    func markTomorrowDirty() {
        tomorrowTasks.sort { lhs, rhs in
            lhs.startMinute == rhs.startMinute
                ? lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
                : lhs.startMinute < rhs.startMinute
        }
        tomorrowIsDirty = tomorrowTasks != tomorrowBaselineTasks
        tomorrowValidationIssues = validateTomorrow(tomorrowTasks)
    }

    func saveTomorrowPlan() {
        guard let worker, !isSavingTomorrow else { return }
        let warningIDs = Set(tomorrowValidationIssues.compactMap { issue -> UUID? in
            if case .routineConflict(let id, _, _, _, _) = issue { return id }
            return nil
        })
        for index in tomorrowTasks.indices where warningIDs.contains(tomorrowTasks[index].id) {
            tomorrowTasks[index].routineOverride = true
        }
        tomorrowValidationIssues = validateTomorrow(tomorrowTasks)
        guard tomorrowValidationIssues.allSatisfy({ $0.severity == .warning }) else {
            errorMessage = "Tomorrow still has blocking plan errors."
            return
        }
        let date = tomorrowDate
        let planTasks = tomorrowTasks
        let profile = resolver.profile(for: date)
        let plannedIDs = Set(planTasks.map(\.id))
        let remainingAgenda = agendaTasks.filter {
            !WallClock.dhakaCalendar().isDate($0.date, inSameDayAs: date) || !plannedIDs.contains($0.id)
        }
        isSavingTomorrow = true
        Task { [weak self] in
            guard let self else { return }
            do {
                try await worker.saveTomorrow(date: date, tasks: planTasks, profile: profile.kind)
                try await worker.saveAgenda(remainingAgenda)
                self.tomorrowBaselineTasks = planTasks
                self.tomorrowIsDirty = false
                self.agendaTasks = remainingAgenda
                self.isSavingTomorrow = false
            } catch {
                self.isSavingTomorrow = false
                self.errorMessage = "Could not save Tomorrow: \(error.localizedDescription)"
            }
        }
    }

    func updateTodayTask(_ updated: PlanTask, autosave: Bool = false) {
        guard let index = tasks.firstIndex(where: { $0.id == updated.id }), tasks[index] != updated else { return }
        registerTaskUndo(actionName: "Edit Task", persistence: autosave ? .todayAgenda : .none)
        tasks[index] = updated
        markPlanDirty()
        if autosave { scheduleAgendaTodayAutosave() }
    }

    /// The screen-break detail editor exposes the editable task name and its
    /// execution fields. Changes debounce into the ordinary Today save path so
    /// the active Modified snapshot, Diff, SQLite row, and projections agree.
    func updateBreakTask(_ updated: PlanTask) {
        guard let index = tasks.firstIndex(where: { $0.id == updated.id }), tasks[index] != updated else { return }
        tasks[index] = updated
        if currentCheckIn?.taskID == updated.id {
            currentCheckIn?.description = updated.description ?? ""
            scheduleCheckInSave()
        }
        markPlanDirty()
        breakTaskSaveTask?.cancel()
        breakTaskSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            guard let self, !Task.isCancelled else { return }
            for _ in 0..<8 where self.isSavingPlan {
                try? await Task.sleep(for: .milliseconds(250))
            }
            guard self.planIsDirty, !self.isSavingPlan else { return }
            self.savePlan()
        }
    }

    func updateTomorrowTask(_ updated: PlanTask, autosave: Bool = false) {
        guard let index = tomorrowTasks.firstIndex(where: { $0.id == updated.id }), tomorrowTasks[index] != updated else { return }
        registerTaskUndo(actionName: "Edit Task", persistence: autosave ? .tomorrowAgenda : .none)
        tomorrowTasks[index] = updated
        markTomorrowDirty()
        if autosave { scheduleAgendaTomorrowAutosave() }
    }

    func taskCyclesChanged(_ id: UUID, previousCycles: Int, tomorrow: Bool = false) {
        var draft = tomorrow ? tomorrowTasks : tasks
        guard let anchor = draft.first(where: { $0.id == id }) else { return }
        let addedMinutes = max(0, anchor.cycles - previousCycles) * 30
        guard addedMinutes > 0 else {
            if tomorrow { normalizeTomorrowSubtasks(for: id) }
            else { normalizeCoreTasks(for: id) }
            return
        }
        guard let shifted = TimelineScheduler.tasksAfterExpanding(
            draft,
            taskID: id,
            previousCycles: previousCycles,
            protectedRanges: protectedRestRanges
        ) else {
            if tomorrow, let index = tomorrowTasks.firstIndex(where: { $0.id == id }) {
                tomorrowTasks[index].cycles = previousCycles
                tomorrowTasks[index].durationMinutes = nil
                markTomorrowDirty()
            } else if let index = tasks.firstIndex(where: { $0.id == id }) {
                tasks[index].cycles = previousCycles
                tasks[index].durationMinutes = nil
                markPlanDirty()
            }
            errorMessage = "The later tasks cannot be pushed without crossing midnight."
            return
        }
        draft = shifted
        if tomorrow {
            tomorrowTasks = draft
            normalizeTomorrowSubtasks(for: id)
        } else {
            tasks = draft
            normalizeCoreTasks(for: id)
        }
    }

    func insertTask(before taskID: UUID, tomorrow: Bool = false) {
        insertTask(relativeTo: taskID, after: false, tomorrow: tomorrow)
    }

    func insertTask(after taskID: UUID, tomorrow: Bool = false) {
        insertTask(relativeTo: taskID, after: true, tomorrow: tomorrow)
    }

    private func insertTask(relativeTo taskID: UUID, after: Bool, tomorrow: Bool) {
        var draft = tomorrow ? tomorrowTasks : tasks
        guard let anchor = draft.first(where: { $0.id == taskID }), anchor.hasScheduledTime else { return }
        let insertionMinute = after ? anchor.endMinute : anchor.startMinute
        guard insertionMinute < 1_440 else {
            errorMessage = "A task cannot be inserted after midnight."
            return
        }
        guard shiftTimelineTasks(&draft, startingAt: insertionMinute, by: 30, excluding: after ? taskID : nil) else {
            errorMessage = "The later tasks cannot be pushed without crossing midnight."
            return
        }
        let task = PlanTask(
            title: "New task", startMinute: insertionMinute, cycles: 1, mvp: "",
            coreTasks: [CoreTask(title: ""), CoreTask(title: ""), CoreTask(title: "")],
            quickCapture: false, timeAssigned: true
        )
        registerTaskUndo(actionName: "Insert Task", persistence: .none)
        draft.append(task)
        registerNewTask(task.id)
        if tomorrow {
            tomorrowTasks = draft
            markTomorrowDirty()
        } else {
            userRequestedEditing = true
            isEditingPlan = true
            tasks = draft
            markPlanDirty()
        }
    }

    private func shiftTimelineTasks(
        _ draft: inout [PlanTask], startingAt threshold: Int, by minutes: Int, excluding excludedID: UUID?
    ) -> Bool {
        guard minutes > 0 else { return true }
        let movingIDs = Set(draft.filter {
            $0.hasScheduledTime && $0.startMinute >= threshold && $0.id != excludedID
                && !isTimelineAnchor($0)
        }.map(\.id))
        var occupied: [Range<Int>] = protectedRestRanges
        occupied += draft.compactMap { task in
            guard task.hasScheduledTime, !movingIDs.contains(task.id) else { return nil }
            return task.startMinute..<task.endMinute
        }
        let orderedIDs = draft.filter { movingIDs.contains($0.id) }
            .sorted { $0.startMinute < $1.startMinute }.map(\.id)
        for id in orderedIDs {
            guard let index = draft.firstIndex(where: { $0.id == id }) else { continue }
            let duration = draft[index].endMinute - draft[index].startMinute
            var candidate = draft[index].startMinute + minutes
            while let collision = occupied
                .filter({ candidate < $0.upperBound && candidate + duration > $0.lowerBound })
                .min(by: { $0.lowerBound < $1.lowerBound }) {
                candidate = collision.upperBound
            }
            guard candidate + duration <= 1_440 else { return false }
            draft[index].startMinute = candidate
            occupied.append(candidate..<(candidate + duration))
        }
        return true
    }

    private func isTimelineAnchor(_ task: PlanTask) -> Bool {
        let title = task.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return task.fixedRole != nil || task.isRoutineBlock || title == "rest" || title == "break"
    }

    private var protectedRestRanges: [Range<Int>] {
        [300..<360, 660..<720, 1_020..<1_080, 1_380..<1_440]
    }

    func addTask() {
        addTask(in: nil)
    }

    func addTask(in segment: PlanningSegment?) {
        userRequestedEditing = true
        isEditingPlan = true
        let nextStart: Int
        if let segment {
            guard let slot = validator.firstUnusedSlot(
                in: tasks, startingAt: segment.startMinute, before: segment.endMinute
            ) else {
                errorMessage = "No unused half-hour slot remains in the \(displayName(for: segment))."
                return
            }
            nextStart = slot
        } else {
            nextStart = PlanningSegment.morning.startMinute
        }
        let task = PlanTask(
            title: "New task", startMinute: nextStart, cycles: 1, mvp: "",
            coreTasks: segment == nil ? [] : [CoreTask(title: ""), CoreTask(title: ""), CoreTask(title: "")],
            quickCapture: segment == nil,
            timeAssigned: segment != nil
        )
        registerTaskUndo(actionName: "Add Task", persistence: .none)
        tasks.append(task)
        registerNewTask(task.id)
        markPlanDirty()
    }

    /// Adds a scheduled task to a non-gated display range, such as Midnight.
    /// This range is intentionally separate from `PlanningSegment` so it does
    /// not create or alter a planning-cycle requirement.
    func addTask(startingAt start: Int, before end: Int) {
        userRequestedEditing = true
        isEditingPlan = true
        guard let slot = validator.firstUnusedSlot(in: tasks, startingAt: start, before: end) else {
            errorMessage = "No unused half-hour slot remains in this time range."
            return
        }
        let task = PlanTask(
            title: "New task", startMinute: slot, cycles: 1, mvp: "",
            coreTasks: [CoreTask(title: ""), CoreTask(title: ""), CoreTask(title: "")],
            quickCapture: false, timeAssigned: true
        )
        registerTaskUndo(actionName: "Add Task", persistence: .none)
        tasks.append(task)
        registerNewTask(task.id)
        markPlanDirty()
    }

    func displayName(for segment: PlanningSegment) -> String {
        segment == .evening ? "Night Block" : segment.title
    }

    func removeTasks(at offsets: IndexSet) {
        guard !offsets.isEmpty else { return }
        registerTaskUndo(actionName: "Delete Task", persistence: .none)
        tasks.remove(atOffsets: offsets)
        markPlanDirty()
    }

    func removeTask(id: UUID, autosave: Bool = false) {
        guard tasks.contains(where: { $0.id == id }) else { return }
        registerTaskUndo(actionName: "Delete Task", persistence: autosave ? .todayAgenda : .none)
        tasks.removeAll { $0.id == id }
        markPlanDirty()
        if autosave { scheduleAgendaTodayAutosave() }
    }

    func beginEditingPlan() {
        userRequestedEditing = true
        isEditingPlan = true
    }

    func cancelEditingPlan() {
        tasks = baselineTasks
        let issues = currentValidation(tasks)
        validationIssues = issues
        planIsDirty = false
        let committed = hasInitialPlan && blockingIssues(in: issues).isEmpty
        planMessage = committed ? "Today is planned." : "Today plan is incomplete."
        isArmed = committed
        isEditingPlan = !committed
        userRequestedEditing = false
        tick()
    }

    func moveTask(id: UUID, by offset: Int) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        let destination = index + offset
        guard tasks.indices.contains(destination) else { return }
        let anchor = tasks.map(\.startMinute).min() ?? clock.minuteOfDay(for: snapshot.cycleStart)
        tasks.swapAt(index, destination)
        var cursor = anchor
        for taskIndex in tasks.indices {
            tasks[taskIndex].startMinute = cursor
            cursor = tasks[taskIndex].endMinute
        }
        markPlanDirty()
    }

    func moveTasks(from source: IndexSet, to destination: Int) {
        tasks.move(fromOffsets: source, toOffset: destination)
        reflowTasks()
        markPlanDirty()
    }

    func normalizeCoreTasks(for taskIndex: Int) {
        guard tasks.indices.contains(taskIndex) else { return }
        while tasks[taskIndex].coreTasks.count < 3 { tasks[taskIndex].coreTasks.append(CoreTask(title: "")) }
        markPlanDirty()
    }

    func normalizeCoreTasks(for id: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        normalizeCoreTasks(for: index)
    }

    func markPlanDirty() {
        // SwiftUI row changes also fire when a plan is reloaded from disk.
        // Compare against the loaded baseline so programmatic refreshes never
        // turn a saved plan back into a blocking, dirty plan.
        let planningChanged = refreshPlanningState(at: now)
        tasks.sort { lhs, rhs in
            lhs.startMinute == rhs.startMinute ? lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending : lhs.startMinute < rhs.startMinute
        }
        let isActuallyDirty = tasks != baselineTasks
        if isActuallyDirty != planIsDirty { planIsDirty = isActuallyDirty }
        let issues = currentValidation(tasks)
        if planningChanged || issues != validationIssues { validationIssues = issues }
        if isPlanCommitted {
            isArmed = true
        } else if isActuallyDirty || !issues.isEmpty {
            isArmed = false
        }
    }

    func addSubtask(to taskID: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == taskID }) else { return }
        registerTaskUndo(actionName: "Add Subtask", persistence: .none)
        tasks[index].coreTasks.append(CoreTask(title: ""))
        markPlanDirty()
    }

    func removeSubtask(taskID: UUID, subtaskID: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == taskID }) else { return }
        let minimum = tasks[index].quickCapture == true ? 0 : 3
        guard tasks[index].coreTasks.count > minimum else { return }
        registerTaskUndo(actionName: "Delete Subtask", persistence: .none)
        tasks[index].coreTasks.removeAll { $0.id == subtaskID }
        markPlanDirty()
    }

    func toggleCollapsed(_ taskID: UUID) {
        if collapsedTaskIDs.contains(taskID) { collapsedTaskIDs.remove(taskID) } else { collapsedTaskIDs.insert(taskID) }
    }

    func allTasksCollapsed(_ target: [PlanTask]) -> Bool {
        !target.isEmpty && target.allSatisfy { collapsedTaskIDs.contains($0.id) }
    }

    func toggleAllTasksCollapsed(_ target: [PlanTask]) {
        let ids = Set(target.map(\.id))
        if allTasksCollapsed(target) {
            collapsedTaskIDs.subtract(ids)
        } else {
            collapsedTaskIDs.formUnion(ids)
        }
    }

    private func registerNewTask(_ id: UUID) {
        knownTaskIDs.insert(id)
        collapsedTaskIDs.remove(id)
        requestedTaskNameFocusID = id
    }

    private func collapseNewTasks() {
        let currentIDs = Set(tasks.map(\.id) + tomorrowTasks.map(\.id) + agendaTasks.map(\.id))
        collapsedTaskIDs.formUnion(currentIDs.subtracting(knownTaskIDs))
        collapsedTaskIDs.formIntersection(currentIDs)
        knownTaskIDs = currentIDs
    }

    func toggleTaskCompletion(_ taskID: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == taskID }) else { return }
        registerTaskUndo(actionName: "Toggle Task Completion", persistence: .todayPlan)
        tasks[index].isComplete.toggle()
        markPlanDirty()
        savePlan()
    }

    func toggleSubtaskCompletion(taskID: UUID, subtaskID: UUID) {
        guard let taskIndex = tasks.firstIndex(where: { $0.id == taskID }),
              let subtaskIndex = tasks[taskIndex].coreTasks.firstIndex(where: { $0.id == subtaskID }) else { return }
        registerTaskUndo(actionName: "Toggle Subtask Completion", persistence: .todayPlan)
        tasks[taskIndex].coreTasks[subtaskIndex].isComplete.toggle()
        markPlanDirty()
        savePlan()
    }

    func rescheduleTask(_ taskID: UUID, to date: Date) {
        moveTask(taskID, fromToday: true, to: date)
    }

    func moveAgendaTask(_ taskID: UUID, to date: Date) {
        moveTask(taskID, fromToday: false, to: date)
    }

    private func moveTask(_ taskID: UUID, fromToday: Bool, to requestedDate: Date) {
        guard let worker else { return }
        let calendar = WallClock.dhakaCalendar()
        let date = calendar.startOfDay(for: requestedDate)
        let today = calendar.startOfDay(for: now)
        let targetIsToday = calendar.isDate(date, inSameDayAs: today)
        let targetIsTomorrow = calendar.isDate(date, inSameDayAs: tomorrowDate)
        let todayIndex = fromToday ? tasks.firstIndex(where: { $0.id == taskID }) : nil
        let agendaIndex = agendaTasks.firstIndex(where: { $0.id == taskID })
        let tomorrowIndex = tomorrowTasks.firstIndex(where: { $0.id == taskID })
        guard todayIndex != nil || agendaIndex != nil || tomorrowIndex != nil else { return }

        let sourceDate: Date
        if todayIndex != nil { sourceDate = today }
        else if let agendaIndex { sourceDate = agendaTasks[agendaIndex].date }
        else { sourceDate = tomorrowDate }
        guard !calendar.isDate(sourceDate, inSameDayAs: date) else { return }

        let sourceTask: PlanTask
        if let todayIndex {
            sourceTask = tasks[todayIndex]
        } else if let agendaIndex {
            sourceTask = agendaTasks[agendaIndex].task
        } else if let tomorrowIndex {
            sourceTask = tomorrowTasks[tomorrowIndex]
        } else {
            return
        }
        guard !sourceTask.isComplete, sourceTask.fixedRole == nil else { return }

        var movedTask = sourceTask
        movedTask.routineOverride = false
        let sameDay: [PlanTask]
        if targetIsToday {
            sameDay = tasks.filter { $0.id != taskID } + [movedTask]
        } else if targetIsTomorrow {
            sameDay = tomorrowTasks.filter { $0.id != taskID } + [movedTask]
        } else {
            sameDay = agendaTasks.filter {
                $0.id != taskID && calendar.isDate($0.date, inSameDayAs: date)
            }.map(\.task) + [movedTask]
        }
        let issues = validator.validate(
            tasks: sameDay, profile: resolver.profile(for: date), minimumCycles: 0,
            requireFixedTasks: false, requireTaskDetails: false, scheduledDate: date, now: now
        )
        let blockers = issues.filter { $0.severity == .error }
        guard blockers.isEmpty else {
            errorMessage = blockers.map(\.description).joined(separator: "\n")
            return
        }
        if issues.contains(where: { $0.severity == .warning }) { movedTask.routineOverride = true }

        let sourceWasToday = todayIndex != nil
        tasks.removeAll { $0.id == taskID }
        tomorrowTasks.removeAll { $0.id == taskID }
        agendaTasks.removeAll { $0.id == taskID }

        if targetIsToday {
            tasks.append(movedTask)
            UserDefaults.standard.set(true, forKey: "todayFilterShowUser")
            markPlanDirty()
        } else if targetIsTomorrow {
            tomorrowTasks.append(movedTask)
            UserDefaults.standard.set(true, forKey: "tomorrowFilterShowUser")
            markTomorrowDirty()
        } else {
            agendaTasks.append(AgendaTask(date: date, task: movedTask))
        }
        agendaTasks.sort(by: agendaSort)
        collapseNewTasks()
        let remainingSourceTasks = tasks
        let destinationTasks = tasks
        let previousReschedule = rescheduleTaskQueue
        rescheduleTaskQueue = Task { [weak self] in
            await previousReschedule?.value
            guard !Task.isCancelled else { return }
            guard let self else { return }
            do {
                if sourceWasToday {
                    try await worker.rescheduleTodayTask(
                        taskID, to: date, sourceDate: today, remainingTasks: remainingSourceTasks,
                        profile: self.dayProfile.kind, segment: self.activeSegment
                    )
                    self.baselineTasks = remainingSourceTasks
                } else if targetIsToday {
                    try await worker.rescheduleTaskIntoToday(
                        taskID, date: today, tasks: destinationTasks,
                        profile: self.dayProfile.kind, segment: self.activeSegment
                    )
                    self.baselineTasks = destinationTasks
                    self.hasPersistedToday = true
                } else {
                    try await worker.rescheduleTask(taskID, to: date)
                }
                self.markPlanDirty()
                self.markTomorrowDirty()
                self.planMessage = self.isPlanCommitted ? "Today is planned." : "Today plan is incomplete."
            } catch {
                self.errorMessage = "Could not reschedule task: \(error.localizedDescription)"
                self.reloadVault(force: true)
            }
        }
    }

    func addAgendaTask(_ task: PlanTask, on date: Date) {
        guard let worker else { return }
        var scheduledTask = task
        scheduledTask.routineOverride = false
        var entry = AgendaTask(date: WallClock.dhakaCalendar().startOfDay(for: date), task: scheduledTask)
        let sameDay = (agendaTasks + [entry]).filter { WallClock.dhakaCalendar().isDate($0.date, inSameDayAs: date) }.map(\.task)
        let issues = validator.validate(
            tasks: sameDay,
            profile: resolver.profile(for: date),
            minimumCycles: 0,
            requireFixedTasks: false,
            requireTaskDetails: false,
            scheduledDate: date,
            now: now
        )
        let blockers = issues.filter { $0.severity == .error }
        guard blockers.isEmpty else {
            errorMessage = blockers.map(\.description).joined(separator: "\n")
            return
        }
        if issues.contains(where: { $0.severity == .warning }) {
            scheduledTask.routineOverride = true
            entry.task = scheduledTask
        }
        registerTaskUndo(actionName: "Add Task", persistence: .agenda)
        agendaTasks = (agendaTasks + [entry]).sorted(by: agendaSort)
        registerNewTask(entry.id)
        Task { [weak self] in
            guard let self else { return }
            do { try await worker.saveAgenda(self.agendaTasks) }
            catch { self.errorMessage = "Could not add scheduled task: \(error.localizedDescription)" }
        }
    }

    func toggleAgendaTaskCompletion(_ taskID: UUID) {
        guard let worker, let index = agendaTasks.firstIndex(where: { $0.id == taskID }) else { return }
        registerTaskUndo(actionName: "Toggle Task Completion", persistence: .agenda)
        agendaTasks[index].task.isComplete.toggle()
        Task { [weak self] in
            guard let self else { return }
            do { try await worker.saveAgenda(self.agendaTasks) }
            catch { self.errorMessage = "Could not update agenda task: \(error.localizedDescription)" }
        }
    }

    func updateAgendaTask(_ updated: PlanTask) {
        guard let index = agendaTasks.firstIndex(where: { $0.id == updated.id }), agendaTasks[index].task != updated else { return }
        registerTaskUndo(actionName: "Edit Task", persistence: .agenda)
        agendaTasks[index].task = updated
        agendaTasks.sort(by: agendaSort)
        agendaSaveTask?.cancel()
        agendaSaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled, let self, let worker = self.worker else { return }
            do { try await worker.saveAgenda(self.agendaTasks) }
            catch { self.errorMessage = "Could not update agenda: \(error.localizedDescription)" }
        }
    }

    func deleteAgendaTask(_ taskID: UUID) {
        guard let worker, agendaTasks.contains(where: { $0.id == taskID }) else { return }
        registerTaskUndo(actionName: "Delete Task", persistence: .agenda)
        agendaTasks.removeAll { $0.id == taskID }
        Task { [weak self] in
            do { try await worker.deleteTask(taskID) }
            catch {
                self?.errorMessage = "Could not delete agenda task: \(error.localizedDescription)"
                self?.reloadVault(force: true)
            }
        }
    }

    func scheduleAgendaTodayAutosave() {
        agendaPlanSaveTask?.cancel()
        agendaPlanSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, let self, self.planIsDirty, let worker = self.worker else { return }
            let edited = self.tasks
            do {
                try await worker.saveAgendaEdits(date: self.now, tasks: edited, profile: self.dayProfile.kind)
                self.baselineTasks = edited
                self.markPlanDirty()
                let blockers = self.blockingIssues(in: self.currentValidation(edited))
                let committed = self.hasInitialPlan && blockers.isEmpty
                self.planMessage = committed ? "Today is planned." : "Today plan is incomplete."
                self.isArmed = committed
            } catch {
                self.errorMessage = "Could not save Agenda edit: \(error.localizedDescription)"
            }
        }
    }

    func scheduleAgendaTomorrowAutosave() {
        agendaTomorrowSaveTask?.cancel()
        agendaTomorrowSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, let self, self.tomorrowIsDirty, let worker = self.worker else { return }
            let edited = self.tomorrowTasks
            let profile = self.resolver.profile(for: self.tomorrowDate)
            do {
                try await worker.saveAgendaEdits(date: self.tomorrowDate, tasks: edited, profile: profile.kind)
                self.tomorrowBaselineTasks = edited
                self.markTomorrowDirty()
            } catch {
                self.errorMessage = "Could not save Tomorrow Agenda edit: \(error.localizedDescription)"
            }
        }
    }

    @discardableResult
    func submitQuickNote(_ text: String, onSaved: (() -> Void)? = nil) -> Bool {
        guard !isSavingQuickNote else { return false }
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return false }
        guard let worker else {
            quickNoteError = "ReFocus local storage is unavailable. Your note has not been saved."
            return false
        }
        isSavingQuickNote = true
        quickNoteError = nil
        let submissionID = quickNoteSubmissionID ?? UUID()
        quickNoteSubmissionID = submissionID
        Task { [weak self] in
            do {
                try await worker.appendQuickNote(line, submissionID: submissionID)
                self?.isSavingQuickNote = false
                self?.quickNoteSubmissionID = nil
                onSaved?()
                self?.refreshQuickNoteExport()
            } catch {
                guard let self else { return }
                self.isSavingQuickNote = false
                self.quickNoteError = error.localizedDescription
            }
        }
        return true
    }

    func setVoiceShortcutStatus(_ status: String) {
        voiceShortcutStatus = status
    }

    func requestVoiceMicrophoneAccess() {
        guard !voiceMicrophoneIsRequesting else { return }
        voiceMicrophoneIsRequesting = true
        voiceStatus = "Requesting microphone access…"
        Task { @MainActor [weak self] in
            let granted = await VoiceMicrophoneAccess.request()
            guard let self else { return }
            self.voiceMicrophoneIsRequesting = false
            self.voiceStatus = granted
                ? "Microphone enabled. Hold the shortcut to record."
                : "Microphone access is off. Enable it in System Settings → Privacy & Security → Microphone."
        }
    }

    func voiceRecordingDidStart() {
        voiceIsRecording = true
        voiceStatus = "Recording… release the shortcut to transcribe."
    }

    func voiceRecordingDidFail(_ message: String) {
        voiceIsRecording = false
        voiceStatus = message
    }

    func voiceRecordingDidFinish(fileURL: URL, id: String, recordedAt: Date) {
        voiceIsRecording = false
        pendingVoiceRecording = (id, fileURL, recordedAt)
        UserDefaults.standard.set(id, forKey: "refocus.voice.pending.id")
        UserDefaults.standard.set(fileURL.path, forKey: "refocus.voice.pending.path")
        UserDefaults.standard.set(recordedAt.timeIntervalSince1970, forKey: "refocus.voice.pending.startedAt")
        voiceHasPendingTranscription = true
        transcribePendingVoiceRecording()
    }

    func retryVoiceTranscription() {
        guard !voiceIsTranscribing else { return }
        guard pendingVoiceRecording != nil else {
            voiceStatus = "There is no saved recording to retry."
            return
        }
        transcribePendingVoiceRecording()
    }

    private func transcribePendingVoiceRecording() {
        guard let clip = pendingVoiceRecording, let worker else {
            voiceStatus = "Recording is saved locally, but ReFocus storage is unavailable."
            return
        }
        voiceTranscriptionTask?.cancel()
        voiceIsTranscribing = true
        voiceStatus = "Transcribing with OpenAI…"
        voiceTranscriptionTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let transcript = try await self.audioTranscriptionClient.transcribe(fileURL: clip.url)
                try await worker.appendVoiceNote(transcript, id: clip.id, recordedAt: clip.recordedAt)
                try? FileManager.default.removeItem(at: clip.url)
                self.pendingVoiceRecording = nil
                self.voiceHasPendingTranscription = false
                UserDefaults.standard.removeObject(forKey: "refocus.voice.pending.id")
                UserDefaults.standard.removeObject(forKey: "refocus.voice.pending.path")
                UserDefaults.standard.removeObject(forKey: "refocus.voice.pending.startedAt")
                self.voiceIsTranscribing = false
                self.voiceStatus = "Transcript saved locally; exporting to Obsidian…"
                self.refreshVoiceNoteExport()
            } catch {
                guard !Task.isCancelled else { return }
                self.voiceIsTranscribing = false
                self.voiceStatus = "Transcription failed; the recording is kept locally. \(error.localizedDescription)"
            }
        }
    }

    func refreshVoiceNoteExport() {
        guard let worker else { return }
        Task { [weak self] in
            let status = await worker.exportVoiceNotes()
            self?.applyVoiceNoteExportStatus(status)
        }
    }

    func retryVoiceNoteExport() { refreshVoiceNoteExport() }

    private func applyVoiceNoteExportStatus(_ status: VoiceNoteExportStatus) {
        voiceNotesDestinationPath = status.destination ?? "Not connected"
        voiceNoteExportMessage = status.message
        voiceNoteExportIssue = status.issue
    }

    private static func loadPendingVoiceRecording() -> (id: String, url: URL, recordedAt: Date)? {
        guard let id = UserDefaults.standard.string(forKey: "refocus.voice.pending.id"),
              let path = UserDefaults.standard.string(forKey: "refocus.voice.pending.path") else { return nil }
        let url = URL(fileURLWithPath: path).standardizedFileURL
        guard let appSupport = try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: false
        ).appendingPathComponent("ReFocus/VoiceQueue", isDirectory: true).standardizedFileURL,
              url.path.hasPrefix(appSupport.path + "/"),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        let timestamp = UserDefaults.standard.double(forKey: "refocus.voice.pending.startedAt")
        guard timestamp > 0 else { return nil }
        return (id, url, Date(timeIntervalSince1970: timestamp))
    }

    func chooseQuickNoteDumpFile() {
        let picker = NSOpenPanel()
        picker.title = "Connect Obsidian Quick Notes"
        picker.message = "Select dump.md in your Obsidian vault. ReFocus will append your quick notes to this file."
        picker.prompt = "Use dump.md"
        picker.canChooseDirectories = false
        picker.canChooseFiles = true
        picker.allowsMultipleSelection = false
        picker.directoryURL = QuickNoteDestination.suggestedURL.deletingLastPathComponent()
        picker.nameFieldStringValue = "dump.md"
        picker.begin { [weak self] response in
            guard response == .OK, let url = picker.url else { return }
            do {
                try QuickNoteDestination.save(url)
                self?.refreshQuickNoteExport()
            } catch {
                self?.quickNoteExportIssue = "Could not connect dump.md: \(error.localizedDescription)"
            }
        }
    }

    func refreshQuickNoteExport() {
        guard let worker else { return }
        Task { [weak self] in
            let status = await worker.exportQuickNotes()
            self?.applyQuickNoteExportStatus(status)
        }
    }

    private func applyQuickNoteExportStatus(_ status: QuickNoteExportStatus) {
        let path = status.destination ?? "Not connected"
        if quickNoteDumpPath != path { quickNoteDumpPath = path }
        if quickNoteExportMessage != status.message { quickNoteExportMessage = status.message }
        if quickNoteExportIssue != status.issue { quickNoteExportIssue = status.issue }
    }

    func scheduleCheckInSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            self?.saveCurrentCheckIn()
        }
    }

    func toggleStreak(_ summary: StreakSummary, day: Int) {
        var components = WallClock.dhakaCalendar().dateComponents([.year, .month], from: now)
        components.day = day
        guard let date = WallClock.dhakaCalendar().date(from: components) else { return }
        let next = (summary.statuses[day] ?? .blank).next
        setStreak(summary.definition, status: next, date: date)
    }

    func setDailyField(_ definition: DailyFieldDefinition, value: String) {
        guard let worker else { return }
        dailyFieldValues[definition.id] = value
        let date = now
        dailyFieldSaveTasks[definition.id]?.cancel()
        dailyFieldSaveTasks[definition.id] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            do {
                try await worker.setDailyFieldValue(definition, value: value, date: date)
                self?.reloadDailyDashboardAnalytics()
            }
            catch { self?.errorMessage = "Could not save \(definition.name): \(error.localizedDescription)" }
        }
    }

    func setHistoricalDailyField(definitionID: String, dateText: String, value: String) {
        guard let worker,
              let definition = dailyFieldDefinitions.first(where: { $0.id == definitionID })
        else { return }
        let formatter = DateFormatter()
        formatter.calendar = WallClock.dhakaCalendar()
        formatter.timeZone = formatter.calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: dateText) else { return }
        if let index = dailyMetricHistory.firstIndex(where: { $0.definitionID == definitionID && $0.date == dateText }) {
            dailyMetricHistory[index].value = value
        } else if !value.isEmpty {
            dailyMetricHistory.append(DailyFieldValue(definitionID: definitionID, date: dateText, value: value))
        }
        let key = "history:\(definitionID):\(dateText)"
        dailyFieldSaveTasks[key]?.cancel()
        dailyFieldSaveTasks[key] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            do {
                try await worker.setDailyFieldValue(definition, value: value, date: date)
                self?.reloadDailyDashboardAnalytics()
            } catch {
                self?.errorMessage = "Could not update historical \(definition.name): \(error.localizedDescription)"
            }
        }
    }

    private func setStreak(_ definition: StreakDefinition, status: StreakStatus, date: Date) {
        guard let worker else { return }
        Task { [weak self] in
            do {
                try await worker.setStreakValue(definition, status: status, date: date)
                self?.reloadStreakSummaries()
                self?.reloadDailyDashboardAnalytics()
            } catch {
                self?.errorMessage = error.localizedDescription
            }
        }
    }

    func toggleLaunchAtLogin() {
        guard canRegisterLaunchAtLogin else { return }
        do {
            if launchAtLogin {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
            refreshLoginStatus()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveCloudPairingToken() {
        let token = cloudPairingToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let worker, !token.isEmpty, !isConnectingCloud else { return }
        isConnectingCloud = true
        cloudConnectionMessage = "Connecting…"
        Task { [weak self] in
            guard let self else { return }
            do {
                try CloudCredentials.savePairingValue(token)
                UserDefaults.standard.set(0, forKey: "cloudSyncCursor")
                let result = try await worker.connectCloudSync()
                self.cloudSyncPaired = true
                self.cloudPairingToken = ""
                self.applyCloudSyncResult(result)
                self.cloudConnectionMessage = result.issue == nil ? "Connected and synced." : "Connected. Sync will retry automatically."
                self.isConnectingCloud = false
                self.startCloudSyncLoop()
                self.reloadVault()
            } catch {
                try? CloudCredentials.clear()
                self.cloudSyncPaired = false
                self.cloudConnectionMessage = "Connection failed: \(error.localizedDescription)"
                self.isConnectingCloud = false
                self.errorMessage = "Could not connect ReFocus sync: \(error.localizedDescription)"
            }
        }
    }

    func pasteCloudPairingToken() {
        guard let value = NSPasteboard.general.string(forType: .string) else {
            cloudConnectionMessage = "The clipboard does not contain text."
            return
        }
        cloudPairingToken = value.trimmingCharacters(in: .whitespacesAndNewlines)
        cloudConnectionMessage = nil
    }

    func disconnectCloudSync() {
        do {
            try CloudCredentials.clear()
            cloudSyncTicker?.cancel()
            cloudSyncTicker = nil
            cloudSyncPaired = false
            cloudSyncStatus = "Local only"
            cloudSyncPendingCount = 0
            cloudSyncIssue = nil
            cloudPairingToken = ""
            cloudConnectionMessage = "Disconnected."
        } catch {
            errorMessage = "Could not remove the pairing token: \(error.localizedDescription)"
        }
    }

    func tick(at date: Date = Date()) {
        let calendar = WallClock.dhakaCalendar()
        let previousDay = calendar.startOfDay(for: now)
        let currentDay = calendar.startOfDay(for: date)
        let previousQuotaKey = Self.unplannedWorkQuotaKey(at: now)
        let currentQuotaKey = Self.unplannedWorkQuotaKey(at: date)
        now = date
        clockDisplay.snapshot = clock.snapshot(at: date)

        if previousQuotaKey != currentQuotaKey {
            unplannedWorkQuotaKey = currentQuotaKey
            unplannedWorkBlocksUsed = 0
            screenBreakSkipsUsed = 0
            refreshUnplannedWorkUsage(at: date, quotaKey: currentQuotaKey)
            refreshScreenBreakSkipUsage(at: date, quotaKey: currentQuotaKey)
        }

        // The dashboard is long-lived. If it stays open across midnight, the
        // ticker must load the new day's plan instead of continuing to show
        // yesterday's tasks (and yesterday's reschedule context).
        if previousDay != currentDay, worker != nil {
            // Clear day-scoped state immediately. This prevents the old day
            // from remaining visible during the asynchronous database read
            // and resets the planning gate against the new Dhaka date.
            dayProfile = resolver.profile(for: date)
            activeSegment = validator.segment(at: date)
            tasks = []
            baselineTasks = []
            hasPersistedToday = false
            initialSegments = []
            planIsDirty = false
            validationIssues = []
            isArmed = false
            isEditingPlan = true
            userRequestedEditing = false
            overlayPauseUntil = nil
            attemptedFinalCaptureDay = nil
            screenBreakSkipsUsed = 0
            unplannedWorkBlocksUsed = 0
            aiDailyUsage = .zero
            cycleReviewFollowUpID = nil
            if let worker {
                Task { [weak self] in
                    if let usage = try? await worker.loadAIUsage(on: date) {
                        self?.aiDailyUsage = usage
                    }
                }
            }
            reloadVault(force: true)
        }

        if refreshPlanningState(at: date) {
            validationIssues = currentValidation(tasks)

            // The active planning gate changes at 12:00, 18:00, and 21:30.
            // Recompute the committed/editing state with the new segment as
            // one operation. Without this, an Evening save remained visually
            // marked as "Saved" after the Late Night gate became active,
            // while the overlay correctly demanded a Late Night save.
            let committed = isPlanCommitted
            planMessage = committed ? "Today is planned." : "Today plan is incomplete."
            isArmed = committed
            isEditingPlan = !committed || planIsDirty || userRequestedEditing
        }

        let minute = clock.minuteOfDay(for: date)
        if minute == 1200, attemptedFinalCaptureDay != currentDay, let worker {
            Task { [weak self] in
                do {
                    _ = try await worker.captureFinalSnapshot(on: currentDay, at: date)
                    self?.attemptedFinalCaptureDay = currentDay
                    self?.loadDiff(on: self?.diffDate ?? currentDay)
                } catch {
                    self?.errorMessage = "Final snapshot capture failed: \(error.localizedDescription)"
                }
            }
        }

        let restriction = refocusPlusEnabled
            ? RefocusPlusPolicy.phase(at: date, startedAt: entertainmentStartedAt).appRestriction
            : nil
        entertainmentAppMonitor.enforce(restriction, at: date) { [weak self] issue in
            guard let self else { return }
            let effectiveIssue = refocusPlusEnabled
                && RefocusPlusPolicy.phase(at: Date(), startedAt: entertainmentStartedAt).appRestriction != nil
                ? issue : nil
            if entertainmentAppIssue != effectiveIssue { entertainmentAppIssue = effectiveIssue }
        }

        if let pauseUntil = overlayPauseUntil {
            if date < pauseUntil {
                if overlayController.mode != nil { overlayController.hide() }
                if isBreakVisible { isBreakVisible = false }
                return
            }
            overlayPauseUntil = nil
        }

        if let gate = screenBreakGate {
            if let dismissAt = gate.dismissAt, date >= dismissAt {
                closeScreenBreak()
            } else {
                if overlayController.mode != .screenBreak { overlayController.showBreak(model: self) }
                if !isBreakVisible { isBreakVisible = true }
                return
            }
        }

        // Only the four allowed live routine Rest windows are full-block screen
        // guards. The overlay offers a temporary 1-, 5-, or 10-minute
        // release, then restores itself until Rest ends.
        if activeRestTask != nil {
            if overlayController.mode != .rest { overlayController.showRest(model: self) }
            if !isBreakVisible { isBreakVisible = true }
            return
        } else if overlayController.mode == .rest {
            overlayController.hide()
            if isBreakVisible { isBreakVisible = false }
        }

        // Periodic five-minute screen breaks remain active around the clock.
        if snapshot.phase == .screenBreak, lastScreenBreakCycleStart != snapshot.cycleStart {
            let cycleStart = snapshot.cycleStart
            lastScreenBreakCycleStart = cycleStart
            screenBreakGate = ScreenBreakGate(cycleStart: cycleStart, scheduledEnd: snapshot.phaseEnd)
            beginCheckIn(id: sessionID(for: cycleStart))
            refreshDueReminders(cycleStart: cycleStart, repeatPrompt: true)
            if let currentTaskID = currentTask?.id {
                collapsedTaskIDs.remove(currentTaskID)
            }
            if !isBreakVisible { isBreakVisible = true }
            overlayController.showBreak(model: self)
            return
        }

        // Planning gates apply from the morning routine through 23:00. The
        // 18:00 save covers only the normal evening through 21:30; at 21:30 a
        // separate late-night gate deliberately relocks until 23:00 is saved.
        guard minute >= 330 && minute < PlanningSegment.lateNight.endMinute else {
            if isArmed { isArmed = false }
            if overlayController.mode == .planningGate { overlayController.hide() }
            if isBreakVisible { isBreakVisible = false }
            return
        }

        // An incomplete Today plan is a persistent planning gate. It is not a
        // five-minute break and therefore does not expire at a clock boundary.
        // An exhausted/protected block with no remaining work is different:
        // it should not cover the dashboard until the next block begins.
        guard isPlanningGateRequired else {
            if isArmed { isArmed = false }
            if overlayController.mode == .planningGate { overlayController.hide() }
            if isBreakVisible { isBreakVisible = false }
            return
        }

        guard isPlanCommitted else {
            if isArmed { isArmed = false }
            if overlayController.mode != .planningGate {
                overlayController.showPlanning(model: self)
            }
            if !isBreakVisible { isBreakVisible = true }
            return
        }

        if overlayController.mode == .planningGate {
            overlayController.hide()
            if isBreakVisible { isBreakVisible = false }
        }
    }

    private func refreshUnplannedWorkUsage(at date: Date, quotaKey: String) {
        guard let worker else { return }
        Task { [weak self] in
            guard let self,
                  let count = try? await worker.unplannedWorkReleaseCount(at: date),
                  self.unplannedWorkQuotaKey == quotaKey else { return }
            self.unplannedWorkBlocksUsed = count
        }
    }

    private func refreshScreenBreakSkipUsage(at date: Date, quotaKey: String) {
        guard let worker else { return }
        Task { [weak self] in
            guard let self,
                  let count = try? await worker.screenBreakSkipCount(on: date),
                  self.unplannedWorkQuotaKey == quotaKey else { return }
            self.screenBreakSkipsUsed = count
        }
    }

    private static func unplannedWorkQuotaKey(at date: Date) -> String {
        let calendar = WallClock.dhakaCalendar()
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d#%d",
            parts.year ?? 0, parts.month ?? 0, parts.day ?? 0,
            UnplannedWorkAllowance.blockIndex(at: date, calendar: calendar)
        )
    }

    func loadDiff(on date: Date) {
        diffDate = WallClock.dhakaCalendar().startOfDay(for: date)
        guard let worker else { return }
        Task { [weak self] in
            guard let self else { return }
            if let result = try? await worker.loadDiff(on: self.diffDate, now: self.now) {
                self.diffInitialSnapshots = result.0
                self.diffFinalSnapshot = result.1
            }
        }
    }

    private func beginCheckIn(id: String) {
        let focusEnd = Calendar.current.date(byAdding: .minute, value: 25, to: snapshot.cycleStart) ?? snapshot.phaseStart
        let task = currentTask
        currentCheckIn = CheckIn(
            id: id,
            taskID: task?.id,
            taskTitle: task?.title ?? currentTaskTitle,
            focusStart: snapshot.cycleStart,
            focusEnd: focusEnd,
            description: task?.description ?? ""
        )
        saveCurrentCheckIn()
    }

    private func finalizeCurrentCheckIn() {
        guard var checkIn = currentCheckIn else { return }
        if let task = checkIn.taskID.flatMap({ id in tasks.first(where: { $0.id == id }) }) {
            checkIn.description = task.description ?? ""
        }
        if checkIn.outcome != .interrupted {
            if let taskID = checkIn.taskID, tasks.first(where: { $0.id == taskID })?.isComplete == true {
                checkIn.outcome = .complete
            } else {
                checkIn.outcome = checkIn.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .missed : .partial
            }
        }
        currentCheckIn = checkIn
        saveCurrentCheckIn()
    }

    private func saveCurrentCheckIn() {
        guard let worker, let checkIn = currentCheckIn else { return }
        let definitions = streakDefinitions.isEmpty ? VaultRepository.defaultStreaks : streakDefinitions
        Task { [weak self] in
            do {
                try await worker.saveCheckIn(checkIn, streaks: definitions)
            } catch {
                self?.errorMessage = error.localizedDescription
            }
        }
    }

    private func reflowTasks() {
        guard var cursor = tasks.first?.startMinute else { return }
        for index in tasks.indices {
            if tasks[index].startMinute >= clock.minuteOfDay(for: now) {
                tasks[index].startMinute = cursor
            }
            cursor = tasks[index].endMinute
        }
    }

    private enum TaskUndoPersistence {
        case none
        case todayPlan
        case todayAgenda
        case tomorrowAgenda
        case agenda
    }

    private struct TaskUndoSnapshot {
        var today: [PlanTask]
        var tomorrow: [PlanTask]
        var agenda: [AgendaTask]
        var collapsed: Set<UUID>
    }

    private func currentTaskUndoSnapshot() -> TaskUndoSnapshot {
        TaskUndoSnapshot(
            today: tasks,
            tomorrow: tomorrowTasks,
            agenda: agendaTasks,
            collapsed: collapsedTaskIDs
        )
    }

    private func registerTaskUndo(actionName: String, persistence: TaskUndoPersistence) {
        let snapshot = currentTaskUndoSnapshot()
        taskUndoManager.registerUndo(withTarget: self) { target in
            target.restoreTaskUndoSnapshot(snapshot, actionName: actionName, persistence: persistence)
        }
        taskUndoManager.setActionName(actionName)
        taskUndoRevision &+= 1
    }

    private func restoreTaskUndoSnapshot(
        _ snapshot: TaskUndoSnapshot,
        actionName: String,
        persistence: TaskUndoPersistence
    ) {
        let outgoing = currentTaskUndoSnapshot()
        taskUndoManager.registerUndo(withTarget: self) { target in
            target.restoreTaskUndoSnapshot(outgoing, actionName: actionName, persistence: persistence)
        }
        taskUndoManager.setActionName(actionName)

        tasks = snapshot.today
        tomorrowTasks = snapshot.tomorrow
        agendaTasks = snapshot.agenda
        collapsedTaskIDs = snapshot.collapsed
        requestedTaskNameFocusID = nil
        markPlanDirty()
        markTomorrowDirty()
        taskUndoRevision &+= 1

        switch persistence {
        case .none:
            break
        case .todayPlan:
            savePlan()
        case .todayAgenda:
            scheduleAgendaTodayAutosave()
        case .tomorrowAgenda:
            scheduleAgendaTomorrowAutosave()
        case .agenda:
            persistAgendaTransition(from: outgoing.agenda, to: snapshot.agenda)
        }
    }

    private func persistAgendaTransition(from oldEntries: [AgendaTask], to newEntries: [AgendaTask]) {
        guard let worker else { return }
        let oldIDs = Set(oldEntries.map(\.id))
        let newIDs = Set(newEntries.map(\.id))
        Task { [weak self] in
            guard let self else { return }
            do {
                for deletedID in oldIDs.subtracting(newIDs) {
                    try await worker.deleteTask(deletedID)
                }
                try await worker.saveAgenda(newEntries)
            } catch {
                self.errorMessage = "Could not persist undone Agenda change: \(error.localizedDescription)"
                self.reloadVault(force: true)
            }
        }
    }

    private func blockingIssues(in issues: [PlanValidationIssue]) -> [PlanValidationIssue] {
        issues.filter(isBlocking)
    }

    @discardableResult
    private func refreshPlanningState(at date: Date) -> Bool {
        let resolvedProfile = resolver.profile(for: date)
        let resolvedSegment = validator.segment(at: date)
        let resolvedMinimum = validator.requiredCycles(
            in: resolvedSegment, at: date, profile: resolvedProfile, tasks: tasks
        )
        let changed = resolvedProfile != dayProfile
            || resolvedSegment != activeSegment
            || resolvedMinimum != requiredCycleMinimum
        if resolvedProfile != dayProfile { dayProfile = resolvedProfile }
        if resolvedSegment != activeSegment { activeSegment = resolvedSegment }
        if resolvedMinimum != requiredCycleMinimum { requiredCycleMinimum = resolvedMinimum }
        return changed
    }

    func isBlocking(_ issue: PlanValidationIssue) -> Bool {
        if issue.severity == .warning { return false }
        return true
    }

    private func currentValidation(_ candidate: [PlanTask]) -> [PlanValidationIssue] {
        let minimumCycles = validator.requiredCycles(
            in: activeSegment, at: now, profile: dayProfile, tasks: candidate
        )
        let issues = validator.validate(
            tasks: candidate,
            profile: dayProfile,
            minimumCycles: minimumCycles,
            requireFixedTasks: false,
            requireTaskDetails: true,
            countedSegment: activeSegment,
            scheduledDate: now,
            now: now
        )
        // Zero capacity is a gate signal, not a task error. When a block has
        // no current/future focus work, completed tasks and protected routine
        // time must not leave a stale red warning in the dashboard. If there
        // is future work, its concrete validation issues (collision, missing
        // details, or protected-window conflict) are still returned above.
        return issues
    }

    private func tomorrowRequiredCycles(_ segment: PlanningSegment, tasks: [PlanTask]) -> Int {
        var parts = WallClock.dhakaCalendar().dateComponents([.year, .month, .day], from: tomorrowDate)
        parts.hour = segment.startMinute / 60
        parts.minute = segment.startMinute % 60
        let start = WallClock.dhakaCalendar().date(from: parts) ?? tomorrowDate
        return validator.requiredCycles(
            in: segment,
            at: start,
            profile: resolver.profile(for: tomorrowDate),
            tasks: tasks
        )
    }

    private func validateTomorrow(_ candidate: [PlanTask]) -> [PlanValidationIssue] {
        var issues = validator.validate(
            tasks: candidate,
            profile: resolver.profile(for: tomorrowDate),
            minimumCycles: 0,
            requireFixedTasks: false,
            requireTaskDetails: true,
            scheduledDate: tomorrowDate,
            now: now
        )
        // Tomorrow is saved only through 21:30. Late Night is intentionally
        // initialized after 21:30 on the actual day.
        for segment in PlanningSegment.preplannedCases {
            let actual = candidate.reduce(0) { $0 + $1.planningCycles(in: segment) }
            let required = tomorrowRequiredCycles(segment, tasks: candidate)
            if actual < required {
                issues.append(.insufficientSegment(segment: segment, actual: actual, required: required))
            }
        }
        return issues
    }

    private func withRecurringFixedTasks(_ existing: [PlanTask], addMissing: Bool = true) -> [PlanTask] {
        var seen = Set<UUID>()
        var result = existing.filter { seen.insert($0.id).inserted }
        for fixed in FixedPlanTasks.daily() {
            if let index = result.firstIndex(where: {
                if $0.fixedRole == fixed.fixedRole || $0.title.caseInsensitiveCompare(fixed.title) == .orderedSame { return true }
                switch fixed.fixedRole {
                case .dayAnalysis: return $0.startMinute == 1200 && $0.title.localizedCaseInsensitiveContains("day analysis")
                case .planTomorrow: return $0.startMinute == 1230 && $0.title.localizedCaseInsensitiveContains("plan tomorrow")
                case .revision: return $0.startMinute == 1260 && $0.title.localizedCaseInsensitiveContains("revision")
                case nil: return false
                }
            }) {
                result[index].fixedRole = fixed.fixedRole
                result[index].title = fixed.title
                result[index].startMinute = fixed.startMinute
                if fixed.fixedRole != .planTomorrow { result[index].cycles = 1 }
                if result[index].mvp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { result[index].mvp = fixed.mvp }
                for subtask in fixed.coreTasks where !result[index].coreTasks.contains(where: {
                    $0.title.caseInsensitiveCompare(subtask.title) == .orderedSame
                }) {
                    result[index].coreTasks.append(subtask)
                }
                while result[index].coreTasks.count < 3 {
                    result[index].coreTasks.append(fixed.coreTasks[result[index].coreTasks.count])
                }
            } else if addMissing {
                result.append(fixed)
            }
        }
        return result.sorted(by: { $0.startMinute < $1.startMinute })
    }

    private func agendaSort(_ lhs: AgendaTask, _ rhs: AgendaTask) -> Bool {
        if lhs.date != rhs.date { return lhs.date < rhs.date }
        let left = lhs.task.hasScheduledTime ? lhs.task.startMinute : Int.max
        let right = rhs.task.hasScheduledTime ? rhs.task.startMinute : Int.max
        return left == right
            ? lhs.task.title.localizedCaseInsensitiveCompare(rhs.task.title) == .orderedAscending
            : left < right
    }

    private func freshCopy(of template: PlanTask) -> PlanTask {
        PlanTask(
            title: template.title,
            description: template.description,
            startMinute: template.startMinute,
            cycles: template.cycles,
            kind: template.kind,
            priority: template.priority,
            difficulty: template.difficulty,
            mvp: template.mvp,
            coreTasks: template.coreTasks.map { CoreTask(title: $0.title) }
        )
    }

    private func sessionID(for cycleStart: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = WallClock.dhakaCalendar()
        formatter.timeZone = formatter.calendar.timeZone
        formatter.dateFormat = "yyyyMMdd-HHmm"
        return formatter.string(from: cycleStart)
    }

    private func startTicker() {
        ticker = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    private func configureStorage(_ url: URL) {
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            worker = try VaultWorker(vaultURL: url)
        } catch {
            worker = nil
            errorMessage = "Could not open ReFocus storage: \(error.localizedDescription)"
            return
        }
        // The database owns live state. iCloud Markdown is output-only, so
        // projection writes must never trigger a broad vault reload.
        watchers = []
        guard let worker else { return }
        Task {
            await worker.refreshProjections()
            if let preferences = try? await worker.loadAIPreferences() {
                self.aiPreferencesDraft = preferences
            }
            if let usage = try? await worker.loadAIUsage(on: self.now) {
                self.aiDailyUsage = usage
            }
        }
        reloadVault()
        refreshQuickNoteExport()
        refreshVoiceNoteExport()
        startCloudSyncLoop()
        startBrowserLimitMonitor(using: worker)
    }

    private func startBrowserLimitMonitor(using worker: VaultWorker) {
        browserLimitTask?.cancel()
        let monitor = BrowserLimitMonitor(
            worker: worker,
            canUsePlusAI: { [weak self] in self?.canUsePlusAI == true },
            classifyPage: { [weak self] page in
                guard let self, await self.canUsePlusAI else { throw CancellationError() }
                return try await self.classifyPageForPlusAI(page)
            },
            onAIStatus: { [weak self] status in
                guard let self, canUsePlusAI, refocusPlusAIStatus != status else { return }
                refocusPlusAIStatus = status
            }
        ) { [weak self] state in
            guard let self else { return }
            if browserLimitUsageSeconds != state.usedSeconds || browserLimitActiveDomain != state.activeDomain {
                browserLimitUsageSeconds = state.usedSeconds
                browserLimitActiveDomain = state.activeDomain
            }
            if state.activeDomain != nil {
                browserLimitSampledAt = state.sampledAt
            }
            if browserLimitAvailableAt != state.availableAt { browserLimitAvailableAt = state.availableAt }
            if browserLimitBudgetSeconds != state.limitSeconds { browserLimitBudgetSeconds = state.limitSeconds }
            if browserExtensionsRemaining != state.extensionsRemaining { browserExtensionsRemaining = state.extensionsRemaining }
            browserExtensionNotice.update(until: state.extensionOfferDeadline) { [weak self] deadline in
                self?.extendBrowserLimit(offeredUntil: deadline)
            }
            if browserLimitStatus != state.message { browserLimitStatus = state.message }
            if closedBrowserTabs != state.closedTabs { closedBrowserTabs = state.closedTabs }
            if entertainmentStartedAt != state.entertainmentStartedAt { entertainmentStartedAt = state.entertainmentStartedAt }
            if entertainmentStatus != state.entertainmentStatus { entertainmentStatus = state.entertainmentStatus }
            if refocusPlusEnabled, let deadline = state.newEntertainmentDeadline {
                entertainmentNotice.show(until: deadline)
            }
        }
        browserLimitMonitor = monitor
        browserLimitTask = Task { [weak self] in
            do {
                let settings = try await worker.loadBrowserLimitSettings()
                self?.browserLimitSettings = settings
                self?.browserLimitDomainsDraft = settings.trackedDomains.joined(separator: ", ")
                await monitor.configure(settings)
                await monitor.prepare()
                while !Task.isCancelled {
                    guard let self else { return }
                    let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
                    await monitor.poll(frontmostBundleID: bundleID, plusEnabled: self.refocusPlusEnabled,
                                       entertainmentRules: self.entertainmentRules)
                    try await Task.sleep(for: .seconds(await monitor.nextPollDelay()))
                }
            } catch {
                self?.browserLimitStatus = "Could not start browser limits: \(error.localizedDescription)"
            }
        }
    }

    private func configureLocalStorage() {
        do {
            let base = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            configureStorage(base.appendingPathComponent("ReFocus/Internal", isDirectory: true))
        } catch {
            errorMessage = "Could not open ReFocus local storage: \(error.localizedDescription)"
        }
    }

    func refreshLoginStatus() {
        launchAtLogin = canRegisterLaunchAtLogin && SMAppService.mainApp.status == .enabled
    }

    private func reloadStreakSummaries() {
        guard let worker else { return }
        let definitions = streakDefinitions
        Task { [weak self] in
            let summaries = (try? await worker.streakSummaries(for: Date(), definitions: definitions)) ?? []
            self?.streakSummaries = summaries
        }
    }

    private func reloadDailyDashboardAnalytics() {
        guard let worker else { return }
        let definitions = streakDefinitions
        let date = now
        Task { [weak self] in
            let analytics = (try? await worker.loadDailyDashboardAnalytics(for: date, definitions: definitions))
                ?? DailyDashboardAnalytics()
            self?.dailyDashboardAnalytics = analytics
            self?.dailyMetricHistory = (try? await worker.loadDailyMetricHistory()) ?? []
        }
    }

    private func reloadStreakData() {
        guard let worker else { return }
        Task { [weak self] in
            guard let self else { return }
            let definitions = (try? await worker.loadStreakDefinitions()) ?? VaultRepository.defaultStreaks
            self.streakDefinitions = definitions
            self.reloadStreakSummaries()
        }
    }

    private func startCloudSyncLoop() {
        cloudSyncTicker?.cancel()
        guard let worker else { return }
        cloudSyncTicker = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.cloudSyncStatus = self.cloudSyncPaired ? "Syncing" : "Checking pairing"
                let result = await worker.syncNow()
                self.applyCloudSyncResult(result)
                if result.changedLocally { self.reloadVault(preservingLocalEdits: true) }
                self.applyQuickNoteExportStatus(await worker.exportQuickNotes())
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    func syncCloudNow() {
        guard let worker else { return }
        Task { [weak self] in
            guard let self else { return }
            self.cloudSyncStatus = self.cloudSyncPaired ? "Syncing" : "Checking pairing"
            let result = await worker.syncNow()
            self.applyCloudSyncResult(result)
            if result.changedLocally { self.reloadVault(preservingLocalEdits: true) }
        }
    }

    private func applyCloudSyncResult(_ result: CloudSyncResult) {
        cloudSyncPaired = result.isPaired
        cloudSyncPendingCount = result.pendingMutations
        cloudSyncIssue = result.issue
        if !result.isPaired {
            cloudSyncStatus = "Local only"
        } else if result.issue != nil {
            cloudSyncStatus = "Needs attention"
        } else {
            cloudSyncStatus = "Synced"
            cloudSyncLastSuccess = Date()
        }
    }

    private func mergeRemoteTasks(
        current: [PlanTask], baseline: [PlanTask], remote: [PlanTask]
    ) -> [PlanTask] {
        let currentByID = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
        let baselineByID = Dictionary(uniqueKeysWithValues: baseline.map { ($0.id, $0) })
        let remoteIDs = Set(remote.map(\.id))
        var merged: [PlanTask] = []

        for remoteTask in remote {
            guard let currentTask = currentByID[remoteTask.id] else {
                if baselineByID[remoteTask.id] == nil { merged.append(remoteTask) }
                continue
            }
            guard let baselineTask = baselineByID[remoteTask.id] else {
                merged.append(currentTask)
                continue
            }
            merged.append(mergeTask(current: currentTask, baseline: baselineTask, remote: remoteTask))
        }
        for currentTask in current where !remoteIDs.contains(currentTask.id) {
            guard let baselineTask = baselineByID[currentTask.id] else {
                merged.append(currentTask)
                continue
            }
            if currentTask != baselineTask { merged.append(currentTask) }
        }
        return merged.sorted(by: taskSort)
    }

    private func mergeTask(current: PlanTask, baseline: PlanTask, remote: PlanTask) -> PlanTask {
        var value = remote
        if current.title != baseline.title { value.title = current.title }
        if current.startMinute != baseline.startMinute { value.startMinute = current.startMinute }
        if current.cycles != baseline.cycles { value.cycles = current.cycles }
        if current.kind != baseline.kind { value.kind = current.kind }
        if current.priority != baseline.priority { value.priority = current.priority }
        if current.difficulty != baseline.difficulty { value.difficulty = current.difficulty }
        if current.mvp != baseline.mvp { value.mvp = current.mvp }
        if current.coreTasks != baseline.coreTasks { value.coreTasks = current.coreTasks }
        if current.isComplete != baseline.isComplete { value.isComplete = current.isComplete }
        if current.fixedRole != baseline.fixedRole { value.fixedRole = current.fixedRole }
        if current.routineOverride != baseline.routineOverride { value.routineOverride = current.routineOverride }
        if current.routineBlock != baseline.routineBlock { value.routineBlock = current.routineBlock }
        if current.durationMinutes != baseline.durationMinutes { value.durationMinutes = current.durationMinutes }
        if current.displayColor != baseline.displayColor { value.displayColor = current.displayColor }
        if current.predefinedKind != baseline.predefinedKind { value.predefinedKind = current.predefinedKind }
        if current.predefinedKey != baseline.predefinedKey { value.predefinedKey = current.predefinedKey }
        if current.predefinedVersion != baseline.predefinedVersion { value.predefinedVersion = current.predefinedVersion }
        if current.quickCapture != baseline.quickCapture { value.quickCapture = current.quickCapture }
        if current.timeAssigned != baseline.timeAssigned { value.timeAssigned = current.timeAssigned }
        return value
    }

    private func taskSort(_ lhs: PlanTask, _ rhs: PlanTask) -> Bool {
        let left = lhs.hasScheduledTime ? lhs.startMinute : Int.max
        let right = rhs.hasScheduledTime ? rhs.startMinute : Int.max
        return left == right
            ? lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            : left < right
    }
}
