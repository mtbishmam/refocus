import AppKit
import ApplicationServices
import RefocusCore

struct WorkspaceOptions: Codable, Equatable {
    var applications = "md.obsidian, notion.id, com.openai.codex"
    var excludedTitles = ""
    var automatic = false
    var restoreAtRestart = false
    var experimentalSpaces = true
    var reopenDocuments = false
    var browser = false
    var shortcuts = false
    var diagnostics = false
    var interval = WorkspacePolicy.defaultCaptureInterval
    var delay = 20
    var retention = 12

    var allowed: Set<String> {
        var ids = Set(applications.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map(String.init))
        ids.subtract(["com.mtbishmam.refocus", "com.mtbishmam.refocus.workspace", "com.apple.finder", "com.apple.dock", "com.apple.loginwindow"])
        ids.subtract(ChromiumWorkspace.ids)
        if browser { ids.formUnion(ChromiumWorkspace.ids) }
        return ids
    }

    func includes(_ window: WorkspaceWindow) -> Bool {
        let exclusions = excludedTitles.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        // A title-free WindowServer record cannot prove it is not excluded.
        if window.desktopMetadataOnly == true && !exclusions.isEmpty { return false }
        return !exclusions.contains { window.title.localizedCaseInsensitiveContains($0) }
    }
}

enum WorkspaceBoot {
    static let id: String? = {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, (2...128).contains(size) else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }()
}

actor WorkspaceEngine {
    struct Result {
        var placed = 0
        var desktops = 0
        var browserTabs = 0
        var issues: [String] = []
        var summary: String {
            "\(placed) window frame(s), \(desktops) verified Desktop placement(s), \(browserTabs) tab(s) opened."
                + (issues.isEmpty ? "" : " \(issues.count) item(s) need attention.")
        }
    }

    struct Capture {
        var snapshot: WorkspaceSnapshot
        var issues: [String]
    }

    func capture(options: WorkspaceOptions, displays: [WorkspaceDisplay], frontmost: String?) async -> Capture {
        let apps = await MainActor.run { NSWorkspace.shared.runningApplications }
        var captured: [WorkspaceApplication] = []
        var issues: [String] = []
        let topology = options.experimentalSpaces ? SpacesAccess.snapshot() : []
        if options.experimentalSpaces && topology.isEmpty { issues.append("Mission Control topology is unavailable.") }
        let allowed = options.allowed
        let scopedApps = apps.filter { app in
            guard let id = app.bundleIdentifier else { return false }
            return allowed.contains(id) && !app.isTerminated
        }
        let owners = Set(scopedApps.filter { !ChromiumWorkspace.ids.contains($0.bundleIdentifier ?? "") }.map(\.processIdentifier))
        let inventory = topology.isEmpty ? [] : WindowAccess.serverInventory(for: owners)
        for app in scopedApps {
            guard let id = app.bundleIdentifier else { continue }
            if ChromiumWorkspace.ids.contains(id) {
                do {
                    let windows = try ChromiumWorkspace.capture(id, displays: displays)
                    if !windows.isEmpty { captured.append(.init(bundleID: id, launchDate: app.launchDate, browser: windows)) }
                } catch { issues.append("\(id): \(error.localizedDescription)") }
                continue
            }
            guard AXIsProcessTrusted(),
                  let windows = WindowAccess.windows(pid: app.processIdentifier, displays: displays, topology: topology, inventory: inventory) else {
                issues.append("\(id): windows are unavailable; check Accessibility or try again when the app is responsive.")
                continue
            }
            let included = windows.map(\.state).filter(options.includes)
            if windows.contains(where: { $0.state.desktopMetadataOnly == true && !options.includes($0.state) }) {
                issues.append("\(id): inactive windows without titles were skipped to respect title exclusions.")
            }
            if !included.isEmpty { captured.append(.init(bundleID: id, launchDate: app.launchDate, windows: included)) }
        }
        let snapshot = WorkspaceSnapshot(boot: WorkspaceBoot.id, displays: displays, spaces: topology,
            frontmost: frontmost.flatMap { options.allowed.contains($0) ? $0 : nil },
            apps: captured.sorted { $0.bundleID < $1.bundleID })
        return Capture(snapshot: snapshot, issues: issues)
    }

    func restore(_ snapshot: WorkspaceSnapshot, options: WorkspaceOptions, displays: [WorkspaceDisplay]) async -> Result {
        var result = Result()
        let spaces = options.experimentalSpaces ? SpacesAccess.snapshot() : []
        let sameBoot = snapshot.boot != nil && snapshot.boot == WorkspaceBoot.id
        var focus: (NSRunningApplication, AXUIElement)?
        var checks: [(app: String, pid: pid_t, window: UInt32, desktop: UInt64, frame: CGRect)] = []
        for saved in snapshot.apps {
            let id = saved.bundleID
            guard options.allowed.contains(id) else { continue }
            let permittedWindows = saved.windows.filter(options.includes)
            guard saved.browser != nil || !permittedWindows.isEmpty else { continue }
            guard let app = await launch(id) else {
                result.issues.append("\(id): could not launch the application.")
                continue
            }
            if let browser = saved.browser, ChromiumWorkspace.ids.contains(id) {
                // Native session restore can be asynchronous after the process launches.
                try? await Task.sleep(for: .seconds(3))
                do {
                    result.browserTabs += try ChromiumWorkspace.restore(id, saved: browser, oldDisplays: snapshot.displays, displays: displays)
                } catch { result.issues.append("\(id): \(error.localizedDescription)") }
                continue
            }
            guard AXIsProcessTrusted() else {
                result.issues.append("\(id): grant the Workspace companion Accessibility permission.")
                continue
            }
            let sameProcess = sameBoot && saved.launchDate != nil && saved.launchDate == app.launchDate
            let pid = app.processIdentifier
            func discover() -> [WindowAccess.Window]? {
                let topology = options.experimentalSpaces ? SpacesAccess.snapshot() : []
                let inventory = topology.isEmpty ? [] : WindowAccess.serverInventory(for: [pid])
                return WindowAccess.windows(pid: pid, displays: displays, topology: topology, inventory: inventory)?
                    .filter { options.includes($0.state) }
            }
            let destinations = Dictionary(uniqueKeysWithValues: permittedWindows.enumerated().compactMap { index, window in
                WorkspacePolicy.desktopDestination(for: window, saved: snapshot.spaces, current: spaces, sameBoot: sameBoot)
                    .map { (index, $0) }
            })
            func match(_ live: [WindowAccess.Window]) -> [Int: Int] {
                WorkspacePolicy.windowMatches(permittedWindows, live.map(\.state), sameProcess: sameProcess,
                                              destinations: destinations)
            }
            var live: [WindowAccess.Window] = []
            for attempt in 0..<7 {
                live = discover() ?? []
                if match(live).count == permittedWindows.count || attempt == 6 { break }
                try? await Task.sleep(for: .milliseconds(700))
            }
            if options.reopenDocuments {
                let existing = Set(live.compactMap { $0.state.document })
                let missing = Set(permittedWindows.compactMap { $0.document }).subtracting(existing)
                for document in missing.sorted() {
                    guard let url = WindowAccess.localFile(document),
                          FileManager.default.fileExists(atPath: url.path),
                          url.pathExtension.lowercased() != "app" else { continue }
                    await openDocument(url, in: app)
                }
                if !missing.isEmpty {
                    try? await Task.sleep(for: .seconds(1))
                    live = discover() ?? live
                }
            }
            let matches = match(live)
            if matches.count < permittedWindows.count {
                let missing = permittedWindows.count - matches.count
                let appName = app.localizedName ?? id
                if live.count < permittedWindows.count {
                    result.issues.append("\(appName): found \(live.count) of \(permittedWindows.count) saved windows; \(missing) could not be restored. Open the missing windows in \(appName) and retry.")
                } else {
                    result.issues.append("\(appName): couldn’t identify \(missing) of \(permittedWindows.count) saved windows. ReFocus left the unmatched windows where they were.")
                }
            }
            for (index, savedWindow) in permittedWindows.enumerated() {
                guard let j = matches[index] else { continue }
                var window = live[j]
                let savedStateKnown = savedWindow.desktopMetadataOnly != true
                if window.state.fullscreen && !savedWindow.fullscreen {
                    guard savedStateKnown else {
                        result.issues.append("\(id): an inactive window is now full screen; exit full screen before moving it.")
                        continue
                    }
                    guard let element = window.element, WindowAccess.flag(element, "AXFullScreen", false) else {
                        result.issues.append("\(id): could not leave full screen."); continue
                    }
                    try? await Task.sleep(for: .milliseconds(700))
                }
                if !(window.state.fullscreen && savedWindow.fullscreen) {
                    if savedStateKnown, window.state.minimized, let element = window.element {
                        WindowAccess.flag(element, kAXMinimizedAttribute, false)
                    }
                    let frame = WorkspacePolicy.destinationFrame(for: savedWindow, previous: snapshot.displays, current: displays)
                    let framed: Bool
                    if options.experimentalSpaces && savedWindow.spaces.count == 1 && !savedWindow.fullscreen {
                        if let target = destinations[index] {
                            if let windowID = window.state.systemID {
                                if let current = await restoreGeometry(window, pid: pid, frame: frame, target: target, displays: displays) {
                                    window = current
                                }
                                checks.append((id, pid, windowID, target, frame))
                            } else {
                                result.issues.append("\(id): the window has no verifiable Desktop identity.")
                            }
                            framed = false
                        } else {
                            result.issues.append("\(id): the saved Desktop is missing.")
                            framed = await WindowAccess.place(window, frame: frame)
                        }
                    } else {
                        framed = await WindowAccess.place(window, frame: frame)
                    }
                    if framed { result.placed += 1 }
                    else if !(options.experimentalSpaces && savedWindow.spaces.count == 1 && !savedWindow.fullscreen) {
                        result.issues.append("\(id): macOS or the app did not keep the saved size and position.")
                    }
                }
                if savedStateKnown && savedWindow.fullscreen && !window.state.fullscreen
                    && !(window.element.map { WindowAccess.flag($0, "AXFullScreen", true) } ?? false) {
                    result.issues.append("\(id): could not enter full screen.")
                }
                if savedStateKnown && savedWindow.minimized
                    && !(window.element.map { WindowAccess.flag($0, kAXMinimizedAttribute, true) } ?? false) {
                    result.issues.append("\(id): could not minimize the window.")
                }
                if snapshot.frontmost == id && savedWindow.focused && !savedWindow.minimized, let element = window.element {
                    focus = (app, element)
                }
            }
        }
        if let (app, window) = focus {
            await MainActor.run { _ = app.activate(options: []) }
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            if options.experimentalSpaces, let primary = snapshot.spaces.first(where: { topology in
                snapshot.apps.first(where: { $0.bundleID == snapshot.frontmost })?.windows
                    .filter(\.focused).contains(where: { $0.spaces.contains(topology.active ?? 0) }) == true
            }), let oldActive = primary.active {
                var targetWindow = WorkspaceWindow(frame: .zero, ordinal: 0)
                targetWindow.spaces = [oldActive]
                if let expected = WorkspacePolicy.desktopDestination(for: targetWindow, saved: snapshot.spaces, current: spaces, sameBoot: sameBoot) {
                    try? await Task.sleep(for: .milliseconds(450))
                    if SpacesAccess.snapshot().first(where: { $0.id == primary.id })?.active != expected {
                        result.issues.append("macOS did not return to the previously active Desktop.")
                    }
                }
            }
        }
        if !checks.isEmpty {
            try? await Task.sleep(for: .milliseconds(180))
            let inventory = WindowAccess.serverInventory(for: Set(checks.map(\.pid)))
            for check in checks {
                guard let current = inventory.first(where: { $0.owner == check.pid && $0.id == check.window }),
                      SpacesAccess.membership(check.window) == [check.desktop] else {
                    result.issues.append("\(check.app): the move to the saved Desktop could not be verified.")
                    continue
                }
                result.desktops += 1
                if WorkspacePolicy.matchesRestoredFrame(current.frame, check.frame) { result.placed += 1 }
                else { result.issues.append("\(check.app): macOS or the app did not keep the saved size and position. Try restoring with that Desktop visible.") }
            }
        }
        return result
    }

    private func restoreGeometry(
        _ window: WindowAccess.Window, pid: pid_t, frame: CGRect, target: UInt64, displays: [WorkspaceDisplay]
    ) async -> WindowAccess.Window? {
        guard let id = window.state.systemID, WindowAccess.owns(id, pid: pid, element: window.element) else {
            return nil
        }
        let original = SpacesAccess.membership(id)
        func boundsMatch() -> Bool {
            WindowAccess.serverFrame(id: id, pid: pid).map { WorkspacePolicy.matchesRestoredFrame($0, frame) } ?? false
        }
        // Drop the old AX reference across Desktop moves: it can go stale
        // when the window disappears from the app's Accessibility tree.
        let handle = WindowAccess.Window(element: nil, state: window.state)
        func writableWindow() async -> WindowAccess.Window? {
            for attempt in 0..<5 {
                let current = SpacesAccess.snapshot()
                let membership = SpacesAccess.membership(id)
                guard current.contains(where: { $0.active.map(membership.contains) == true }) else { return nil }
                if let match = WindowAccess.windows(pid: pid, displays: displays, topology: current, inventory: [])?
                    .first(where: { $0.state.systemID == id && $0.element != nil }),
                   !match.state.fullscreen, WindowAccess.owns(id, pid: pid, element: match.element) { return match }
                if attempt < 4 { try? await Task.sleep(for: .milliseconds(110)) }
            }
            return nil
        }
        func move(to destination: UInt64) async -> Bool {
            if SpacesAccess.membership(id) == [destination] { return true }
            guard await SpacesAccess.move(handle, pid: pid, to: destination) else { return false }
            // WindowServer can confirm the Space before the window manager
            // settles the frame (e.g. returning a previously tiled window).
            try? await Task.sleep(for: .milliseconds(160))
            return SpacesAccess.membership(id) == [destination]
        }

        if boundsMatch(), await move(to: target), boundsMatch() { return nil }

        let topology = SpacesAccess.snapshot()
        let active = topology.first(where: { $0.orderedSpaces.contains { $0.id == target && $0.kind == 0 } })?.active
        let editDesktop = active == target ? target : WorkspacePolicy.geometryStagingDesktop(for: target, in: topology)
        var refreshed: WindowAccess.Window?
        if let editDesktop, await move(to: editDesktop), let editable = await writableWindow() {
            _ = await WindowAccess.place(editable, frame: frame)
            if editDesktop == target { refreshed = editable }
        }
        let arrived = await move(to: target)
        if !arrived, original.count == 1, let source = original.first, source != target {
            _ = await move(to: source)
        }
        return refreshed
    }

    @MainActor private func launch(_ id: String) async -> NSRunningApplication? {
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first { return app }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.addsToRecentItems = false
        return try? await NSWorkspace.shared.openApplication(at: url, configuration: config)
    }

    @MainActor private func openDocument(_ document: URL, in app: NSRunningApplication) async {
        guard let url = app.bundleURL else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.addsToRecentItems = false
        _ = try? await NSWorkspace.shared.open([document], withApplicationAt: url, configuration: config)
    }
}
