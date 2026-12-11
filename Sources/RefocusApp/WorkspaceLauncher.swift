import AppKit

@MainActor
enum WorkspaceLauncher {
    private static let bundleID = "com.mtbishmam.refocus.workspace"
    private static var helperURL: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ReFocus Workspace.app", isDirectory: true)
    }

    static func start() { launch(showWindow: false) }
    static func open() { launch(showWindow: true) }

    static func stop() {
        for app in runningHelpers { _ = app.terminate() }
    }

    private static var runningHelpers: [NSRunningApplication] {
        let path = helperURL.resolvingSymlinksInPath().path
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).filter {
            !$0.isTerminated && $0.bundleURL?.resolvingSymlinksInPath().path == path
        }
    }

    private static func launch(showWindow: Bool) {
        let url = helperURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            if showWindow { showError("Workspace is available in the packaged ReFocus app.") }
            return
        }
        if !showWindow && !runningHelpers.isEmpty { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = showWindow
        configuration.addsToRecentItems = false
        configuration.allowsRunningApplicationSubstitution = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            if let error, showWindow {
                let message = error.localizedDescription
                Task { @MainActor in showError(message) }
            }
        }
    }

    private static func showError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "Could not open Workspace"
        alert.informativeText = message
        alert.runModal()
    }
}
