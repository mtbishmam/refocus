import AppKit
import RefocusCore

@main
enum RefocusPlusEnforcer {
    @MainActor
    static func main() async {
        // Launch Services starts this one-shot without arguments or privileges.
        // The running parent decides when to request it; this helper accepts
        // no app names, bundle IDs, or process IDs from outside.
        let bundle = Bundle.main.bundleURL
        let helpers = bundle.deletingLastPathComponent()
        let contents = helpers.deletingLastPathComponent()
        let parent = contents.deletingLastPathComponent().resolvingSymlinksInPath()
        guard Bundle.main.bundleIdentifier == "com.mtbishmam.refocus.plus.enforcer",
              helpers.lastPathComponent == "Helpers", contents.lastPathComponent == "Contents",
              Bundle(url: parent)?.bundleIdentifier == "com.mtbishmam.refocus",
              let caller = NSRunningApplication.runningApplications(withBundleIdentifier: "com.mtbishmam.refocus")
                  .first(where: { $0.bundleURL?.resolvingSymlinksInPath().path == parent.path && !$0.isTerminated }),
              let kind = RefocusPlusPolicy.helperQuitScope(at: Date()) else { return }
        let targets = kind.bundleIDs.flatMap {
            NSRunningApplication.runningApplications(withBundleIdentifier: $0)
        }
        guard !targets.isEmpty else { return }
        for app in targets where !app.isTerminated { _ = app.terminate() }
        try? await Task.sleep(for: .seconds(1))
        guard !caller.isTerminated, RefocusPlusPolicy.helperQuitScope(at: Date()) == kind else { return }
        for app in targets where !app.isTerminated { _ = app.forceTerminate() }
    }
}
