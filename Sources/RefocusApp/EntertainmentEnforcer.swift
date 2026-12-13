import AppKit
import RefocusCore
import SwiftUI

// The sandboxed app cannot terminate another app. The bundled, unprivileged
// one-shot helper can only quit the exact supported Stremio bundle.
@MainActor
enum EntertainmentEnforcer {
    static func requestStremioQuit() async throws {
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ReFocus Plus Enforcer.app")
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        _ = try await NSWorkspace.shared.openApplication(at: helper, configuration: configuration)
    }

    static func deadlineText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = WallClock.dhakaCalendar().timeZone
        formatter.dateFormat = "h:mm a"
        return formatter.string(from: date)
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
