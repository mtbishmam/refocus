import AppKit
import RefocusCore

@main
enum RefocusPlusEnforcer {
    @MainActor
    static func main() async {
        // Only accept the real bundled executable, with a fixed target.
        // Nothing is read from user input, and no privilege is requested.
        let bundle = Bundle.main.bundleURL
        let helpers = bundle.deletingLastPathComponent()
        let contents = helpers.deletingLastPathComponent()
        guard Bundle.main.bundleIdentifier == "com.mtbishmam.refocus.plus.enforcer",
              helpers.lastPathComponent == "Helpers", contents.lastPathComponent == "Contents",
              Bundle(url: contents.deletingLastPathComponent())?.bundleIdentifier == "com.mtbishmam.refocus" else { return }
        let identifier = RefocusPlusPolicy.stremioBundleID
        let targets = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
        guard !targets.isEmpty else { return }
        for app in targets where !app.isTerminated { _ = app.terminate() }
        try? await Task.sleep(for: .seconds(4))
        for app in targets where !app.isTerminated { _ = app.forceTerminate() }
    }
}
