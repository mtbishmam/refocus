import AppKit
import RefocusCore
import SwiftUI

@MainActor
enum EntertainmentEnforcer {
    static func requestQuit() async throws {
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ReFocus Plus Enforcer.app")
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        configuration.allowsRunningApplicationSubstitution = false
        _ = try await NSWorkspace.shared.openApplication(at: helper, configuration: configuration)
    }

    static func deadlineText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = WallClock.dhakaCalendar().timeZone
        formatter.dateFormat = "h:mm a"
        return formatter.string(from: date)
    }
}

// Run independently of browser Apple Events, which can wait on Automation
// permission. No app launch observer or timer is needed beyond the main tick.
@MainActor
final class EntertainmentAppMonitor {
    private var inFlight = false
    private var attemptedAt: [pid_t: Date] = [:]
    private var activeKind: RefocusPlusPolicy.AppRestriction?

    func enforce(
        _ restriction: (kind: RefocusPlusPolicy.AppRestriction, deadline: Date)?,
        at now: Date,
        onIssue: @escaping @MainActor (String?) -> Void
    ) {
        activeKind = restriction?.kind
        guard let restriction else {
            attemptedAt.removeAll()
            onIssue(nil)
            return
        }
        let targets = restriction.kind.bundleIDs
            .flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }
            .filter { !$0.isTerminated }
        let runningIDs = Set(targets.map(\.processIdentifier))
        attemptedAt = attemptedAt.filter { runningIDs.contains($0.key) }
        if targets.isEmpty { onIssue(nil); return }
        guard !inFlight,
              runningIDs.contains(where: { now.timeIntervalSince(attemptedAt[$0] ?? .distantPast) >= 5 }) else { return }
        // A newly launched process can be handled on the next tick, even if
        // another instance of the same app was recently closed.
        for pid in runningIDs { attemptedAt[pid] = now }
        inFlight = true
        Task {
            defer { inFlight = false }
            let now = Date()
            guard activeKind == restriction.kind, now < restriction.deadline,
                  RefocusPlusPolicy.helperQuitScope(at: now) == restriction.kind else { return }
            do {
                try await EntertainmentEnforcer.requestQuit()
                try await Task.sleep(for: .seconds(2))
                guard activeKind == restriction.kind else { return }
                let remaining = targets.filter { !$0.isTerminated }
                onIssue(remaining.isEmpty ? nil : "A restricted app did not quit. ReFocus will retry.")
            } catch {
                onIssue("Couldn't quit restricted apps: \(error.localizedDescription)")
            }
        }
    }
}

@MainActor
final class EntertainmentNotice {
    private var panel: NSPanel?
    private var dismissal: Task<Void, Never>?

    func show(until deadline: Date) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
                ?? NSScreen.main else { return }
        dismiss()
        let bounds = screen.visibleFrame
        let frame = NSRect(x: bounds.maxX - 326, y: bounds.maxY - 101, width: 310, height: 76)
        let notice = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        notice.level = .statusBar
        notice.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        notice.backgroundColor = .clear
        notice.isOpaque = false
        notice.hasShadow = true
        notice.ignoresMouseEvents = true
        notice.hidesOnDeactivate = false
        notice.contentView = NSHostingView(rootView:
            VStack(alignment: .leading, spacing: 5) {
                Label("Entertainment timer started", systemImage: "play.circle")
                    .font(.headline)
                Text("Ends at \(EntertainmentEnforcer.deadlineText(deadline)) Dhaka time.")
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        )
        notice.orderFrontRegardless()
        panel = notice
        dismissal = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { self?.dismiss() }
        }
    }

    func dismiss() {
        dismissal?.cancel()
        dismissal = nil
        panel?.orderOut(nil)
        panel = nil
    }
}
