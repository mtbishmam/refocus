import AppKit
import ApplicationServices
import Carbon
import SwiftUI
import UniformTypeIdentifiers
import RefocusCore

@MainActor
final class WorkspaceDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private var timer: Timer?
    private var hotKeys: WorkspaceHotKeys?
    private var observations: [NSObjectProtocol] = []
    private let model = WorkspaceModel()
    private var parentPID: pid_t?
    private var isReady = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let containingApp = Bundle.main.bundleURL.deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().resolvingSymlinksInPath()
        if Bundle.main.bundleURL.pathExtension == "app" {
            // Sandboxed launchers cannot pass argv through Launch Services.
            // Bind to the running ReFocus that actually contains this helper,
            // not any old copy with the same bundle identifier.
            guard let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.mtbishmam.refocus")
                .first(where: { !$0.isTerminated && $0.bundleURL?.resolvingSymlinksInPath().path == containingApp.path })
            else { NSApp.terminate(nil); return }
            parentPID = running.processIdentifier
        }
        hotKeys = WorkspaceHotKeys { [weak self] key in
            if key == 1 { self?.model.save() }
            else { self?.model.restoreLatest() }
        }
        model.shortcutChanged = { [weak self] enabled in self?.hotKeys?.setEnabled(enabled) ?? !enabled }
        model.updateShortcuts()
        model.begin()
        let center = NSWorkspace.shared.notificationCenter
        observations.append(center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] notification in
            let pid = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            Task { @MainActor in
                if let pid, pid == self?.parentPID { NSApp.terminate(nil) }
            }
        })
        observations.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] notification in
            let id = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            Task { @MainActor in self?.model.applicationActivated(id) }
        })
        let lifecycleTimer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                // Some hosts killed before Launch Services finishes registering
                // do not generate a termination notification. Signal 0 checks
                // liveness without sending any signal to another process.
                if let pid = self.parentPID, kill(pid, 0) != 0, errno == ESRCH { NSApp.terminate(nil) }
                else { self.model.poll() }
            }
        }
        timer = lifecycleTimer
        RunLoop.main.add(lifecycleTimer, forMode: .common)
        isReady = true
        if NSApp.isActive { showSettings() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if isReady && sender.isActive { showSettings() }
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if isReady { showSettings() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        observations.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        hotKeys?.setEnabled(false)
    }

    private func showSettings() {
        if window == nil {
            let created = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 610),
                styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            created.title = "Workspace — ReFocus"
            created.isReleasedWhenClosed = false
            created.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            created.contentView = NSHostingView(rootView: WorkspaceSettings(model: model))
            created.center()
            window = created
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

@MainActor
final class WorkspaceModel: ObservableObject {
    private static let accessHelp = "Allow ReFocus Workspace in Privacy & Security. If it already shows On after an update, remove the entry, then add the installed helper again."
    enum Page: String, CaseIterable { case settings = "Settings", profiles = "Profiles", history = "History", diagnostics = "Diagnostics" }
    @Published var page = Page.settings
    @Published var options: WorkspaceOptions {
        didSet {
            if let data = try? JSONEncoder().encode(options) { UserDefaults.standard.set(data, forKey: "workspace.options") }
            if oldValue.shortcuts != options.shortcuts { updateShortcuts() }
            if oldValue.automatic != options.automatic || oldValue.interval != options.interval {
                markCaptureAnchor(Date())
            }
            if oldValue.retention != options.retention { refreshCapacity(prune: true) }
        }
    }
    @Published private(set) var snapshots: [WorkspaceSnapshot] = []
    @Published private(set) var profiles: [WorkspaceProfile] = []
    @Published private(set) var busy = false
    @Published private(set) var trusted = AXIsProcessTrusted()
    @Published private(set) var message = "Save your first workspace while your apps are in the right Spaces."
    @Published private(set) var details: [String] = []
    @Published private(set) var profileIssue: String?
    @Published private(set) var hold = false
    @Published private(set) var automaticCapacity: Int?
    var shortcutChanged: ((Bool) -> Bool)?

    private let archive = WorkspaceArchive(directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("ReFocus Workspace", isDirectory: true))
    private let engine = WorkspaceEngine()
    private var readyAt = Date().addingTimeInterval(35)
    private var captureAnchor = Date()
    private var nextRetry = Date.distantPast
    private var startupRestore: Task<Void, Never>?
    private var lastUserApp = NSWorkspace.shared.frontmostApplication?.bundleIdentifier

    init() {
        var loaded = UserDefaults.standard.data(forKey: "workspace.options")
            .flatMap { try? JSONDecoder().decode(WorkspaceOptions.self, from: $0) } ?? WorkspaceOptions()
        loaded.interval = WorkspacePolicy.captureInterval(loaded.interval)
        options = loaded
    }

    func begin() {
        do { snapshots = try archive.recent() }
        catch { hold = true; message = "Could not read workspace history. Automatic saves are paused." }
        do { profiles = try archive.profiles() }
        catch { profileIssue = "Profiles could not be read. The profile file was left untouched." }
        refreshCapacity()
        let now = Date()
        let previousCapture = UserDefaults.standard.object(forKey: "workspace.captureAnchor") as? Date
        markCaptureAnchor(min(now, previousCapture ?? snapshots.first?.capturedAt ?? now))
        if UserDefaults.standard.bool(forKey: "workspace.restoreIncomplete") {
            hold = true
            message = "The prior restore was incomplete. Retry or save a new workspace to resume automatic saves."
        }
        guard let snapshot = snapshots.first, let previous = snapshot.boot, let boot = WorkspaceBoot.id, previous != boot else { return }
        if UserDefaults.standard.string(forKey: "workspace.restoreSucceededBoot") == boot && !hold {
            return
        }
        hold = true
        guard options.restoreAtRestart else {
            message = "Restart detected. Restore or save a new workspace before automatic saving resumes."
            return
        }
        guard UserDefaults.standard.string(forKey: "workspace.restoreAttemptedBoot") != boot else {
            message = "The startup restore was already attempted. Retry manually or save the current layout."
            return
        }
        let delay = min(120, max(5, options.delay))
        message = "Restart detected. Restoring in \(delay) seconds…"
        startupRestore = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self else { return }
            self.startupRestore = nil
            guard self.options.restoreAtRestart, !self.busy else {
                self.message = "Startup restore skipped. The previous snapshot is still available."
                return
            }
            guard self.checkWindowAccess(for: self.restoreTargets(in: snapshot)) else { return }
            UserDefaults.standard.set(boot, forKey: "workspace.restoreAttemptedBoot")
            self.restore(snapshot)
        }
    }

    func updateShortcuts() {
        if shortcutChanged?(options.shortcuts) == false {
            message = "The Workspace shortcut is already in use. Use the menu or free Control–Option–Command–S/R."
        }
    }

    func requestAccess() {
        trusted = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        systemSettings("Privacy_Accessibility")
    }

    func revealAccessHelper() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    private func checkWindowAccess(for bundleIDs: Set<String>, reportFailure: Bool = true) -> Bool {
        guard !bundleIDs.subtracting(ChromiumWorkspace.ids).isEmpty else { return true }
        trusted = AXIsProcessTrusted()
        if !trusted && reportFailure {
            page = .settings
            message = Self.accessHelp
            details = [Self.accessHelp]
        }
        return trusted
    }

    private func restoreTargets(in snapshot: WorkspaceSnapshot) -> Set<String> {
        Set(snapshot.apps.map(\.bundleID)).intersection(options.allowed)
    }

    func systemSettings(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") { NSWorkspace.shared.open(url) }
    }

    func applicationActivated(_ id: String?) {
        if let id, id != Bundle.main.bundleIdentifier, id != "com.mtbishmam.refocus" { lastUserApp = id }
    }

    func poll() {
        let access = AXIsProcessTrusted()
        if trusted != access { trusted = access }
        let now = Date()
        guard options.automatic, !hold, !busy, (automaticCapacity ?? 0) > 0, now >= readyAt, now >= nextRetry,
              access || options.allowed.isSubset(of: ChromiumWorkspace.ids) else { return }
        if captureAnchor > now { markCaptureAnchor(now) }
        if now.timeIntervalSince(captureAnchor) >= Double(WorkspacePolicy.captureInterval(options.interval)) {
            // Retry a failed capture later without restarting the six-hour clock.
            nextRetry = now.addingTimeInterval(300)
            save(manual: false)
        }
    }

    func save(manual: Bool = true) {
        guard !busy, manual || (options.automatic && !hold && (automaticCapacity ?? 0) > 0 && Date() >= readyAt) else { return }
        if manual {
            startupRestore?.cancel()
            startupRestore = nil
        }
        capture(manual: manual) { snapshot in
            try self.archive.save(snapshot, retention: self.options.retention, automatic: !manual)
            self.snapshots = try self.archive.recent()
            self.refreshCapacity()
            self.markCaptureAnchor(snapshot.capturedAt)
            self.setHold(false)
            self.message = "Saved \(snapshot.apps.count) application(s)."
        }
    }

    private func capture(manual: Bool, use: @escaping (WorkspaceSnapshot) throws -> Void) {
        let selection = options
        guard checkWindowAccess(for: selection.allowed, reportFailure: manual) else { return }
        busy = true
        let displays = SpacesAccess.displays()
        let frontmost = lastUserApp
        Task { [weak self] in
            guard let self else { return }
            let capture = await engine.capture(options: selection, displays: displays, frontmost: frontmost)
            defer { busy = false }
            details = capture.issues + (selection.diagnostics
                ? ["Captured \(capture.snapshot.displays.count) display(s) and \(capture.snapshot.spaces.flatMap(\.orderedSpaces).count) Space(s)."]
                : [])
            guard !capture.snapshot.apps.isEmpty else {
                message = "Nothing saved. Open a selected app and grant Accessibility if needed."
                return
            }
            guard selection == options else { message = "Settings changed during capture. Please try again."; return }
            guard manual || (capture.issues.isEmpty && options.automatic && !hold) else {
                message = "Automatic save skipped to protect the previous snapshot."
                return
            }
            do {
                try use(capture.snapshot)
                if !capture.issues.isEmpty { message += " Some data was unavailable; see Diagnostics." }
            } catch { message = "Could not save the workspace: \(error.localizedDescription)" }
        }
    }

    func restoreLatest() {
        guard let latest = snapshots.first else { message = "No valid snapshot yet."; return }
        restore(latest)
    }

    func restore(_ snapshot: WorkspaceSnapshot, fromProfile: Bool = false) {
        guard !busy, checkWindowAccess(for: restoreTargets(in: snapshot)) else { return }
        startupRestore?.cancel()
        startupRestore = nil
        if !fromProfile { setHold(true) }
        busy = true
        message = "Restoring workspace…"
        let selection = options
        let displays = SpacesAccess.displays()
        Task { [weak self] in
            guard let self else { return }
            let result = await engine.restore(snapshot, options: selection, displays: displays)
            details = result.issues
            message = result.summary
            // Named layouts are never rotated, so a partial profile restore
            // doesn't need to suspend the separate rolling history.
            if !fromProfile { setHold(!result.issues.isEmpty) }
            if result.issues.isEmpty, let boot = WorkspaceBoot.id {
                UserDefaults.standard.set(boot, forKey: "workspace.restoreSucceededBoot")
            }
            if hold { message += " Automatic saving stays paused to protect the snapshot." }
            readyAt = Date().addingTimeInterval(30)
            busy = false
        }
    }

    private func setHold(_ value: Bool) {
        hold = value
        UserDefaults.standard.set(value, forKey: "workspace.restoreIncomplete")
    }

    func resumeAutomaticSaving() {
        startupRestore?.cancel()
        startupRestore = nil
        if let boot = WorkspaceBoot.id { UserDefaults.standard.set(boot, forKey: "workspace.restoreSucceededBoot") }
        setHold(false)
        markCaptureAnchor(Date())
        message = "Automatic saving resumed. Saved profiles were not changed."
    }

    private func markCaptureAnchor(_ date: Date) {
        captureAnchor = date
        nextRetry = .distantPast
        UserDefaults.standard.set(date, forKey: "workspace.captureAnchor")
    }

    private func refreshCapacity(prune: Bool = false) {
        do {
            automaticCapacity = try archive.automaticCapacity(retention: options.retention)
            if prune {
                try archive.pruneAutomatic(retention: options.retention)
                snapshots = try archive.recent()
            }
        } catch {
            automaticCapacity = nil
            if prune { message = "Couldn't rotate automatic history. Saved profiles were not changed." }
        }
    }

    private func name(_ prompt: String, initial: String = "") -> String? {
        let alert = NSAlert()
        alert.messageText = prompt
        alert.addButton(withTitle: "Save"); alert.addButton(withTitle: "Cancel")
        let field = NSTextField(string: initial)
        field.frame.size = NSSize(width: 290, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : String(name.prefix(80))
    }

    func createProfile() {
        guard !busy, profileIssue == nil, let title = name("Name this workspace profile") else { return }
        capture(manual: true) { snapshot in
            if self.persistProfiles(self.profiles + [WorkspaceProfile(name: title, snapshot: snapshot)]) {
                self.message = "Workspace profile saved."
            }
        }
    }

    func rename(_ item: WorkspaceProfile) {
        guard let title = name("Rename workspace profile", initial: item.name) else { return }
        var next = profiles
        next.firstIndex(where: { $0.id == item.id }).map { next[$0].name = title }
        persistProfiles(next)
    }

    func duplicate(_ item: WorkspaceProfile) {
        persistProfiles(profiles + [WorkspaceProfile(name: String((item.name + " Copy").prefix(80)), snapshot: item.snapshot)])
    }

    func update(_ item: WorkspaceProfile) {
        guard !busy else { return }
        capture(manual: true) { snapshot in
            var next = self.profiles
            guard let index = next.firstIndex(where: { $0.id == item.id }) else { return }
            next[index].snapshot = snapshot
            if self.persistProfiles(next) { self.message = "Workspace profile updated." }
        }
    }

    func remove(_ item: WorkspaceProfile) {
        let alert = NSAlert()
        alert.messageText = "Delete “\(item.name)”?"
        alert.informativeText = "This removes only the saved profile, not your windows or snapshot history."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Delete Profile")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        persistProfiles(profiles.filter { $0.id != item.id })
    }

    func export(_ item: WorkspaceProfile) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "ReFocus Workspace.json"
        panel.message = "The exported file can contain titles, file paths, and browser links."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try archive.export(item, to: url); message = "Profile exported." }
        catch { message = error.localizedDescription }
    }

    func importProfile() {
        guard profileIssue == nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let item = try archive.importProfile(from: url)
            if persistProfiles(profiles + [item]) { message = "Profile imported. Nothing was launched." }
        } catch { message = error.localizedDescription }
    }

    @discardableResult private func persistProfiles(_ next: [WorkspaceProfile]) -> Bool {
        guard profileIssue == nil else { return false }
        do { try archive.saveProfiles(next); profiles = next; refreshCapacity(prune: true); return true }
        catch { message = error.localizedDescription; return false }
    }
}

private final class WorkspaceHotKeys {
    private var handler: EventHandlerRef?
    private var references: [EventHotKeyRef] = []
    private let action: (UInt32) -> Void

    init(action: @escaping (UInt32) -> Void) { self.action = action }

    @discardableResult func setEnabled(_ enabled: Bool) -> Bool {
        references.forEach { UnregisterEventHotKey($0) }
        references.removeAll()
        if let handler { RemoveEventHandler(handler); self.handler = nil }
        guard enabled else { return true }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        let target = GetApplicationEventTarget()
        guard InstallEventHandler(target, { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
                key.signature == 0x52465753 else { return OSStatus(eventNotHandledErr) }
            Unmanaged<WorkspaceHotKeys>.fromOpaque(context).takeUnretainedValue().action(key.id)
            return noErr
        }, 1, &type, context, &handler) == noErr else { return false }
        for (id, key) in [kVK_ANSI_S, kVK_ANSI_R].enumerated() {
            var reference: EventHotKeyRef?
            guard RegisterEventHotKey(UInt32(key), UInt32(controlKey | optionKey | cmdKey),
                EventHotKeyID(signature: 0x52465753, id: UInt32(id + 1)), target, 0, &reference) == noErr,
                let reference else { setEnabled(false); return false }
            references.append(reference)
        }
        return true
    }
}
