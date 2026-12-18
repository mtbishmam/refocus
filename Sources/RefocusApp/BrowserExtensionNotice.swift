import AppKit
import OSLog
import RefocusCore
import SwiftUI

/// A mouse-clickable panel that doesn't activate ReFocus or switch Spaces.
@MainActor
final class BrowserExtensionNotice {
    private let logger = Logger(subsystem: "com.mtbishmam.refocus", category: "WebsiteLimits")
    private var panel: NSPanel?
    private var deadline: Date?
    private var dismissal: Task<Void, Never>?

    func update(until deadline: Date?, accept: @escaping @MainActor (Date) -> Void) {
        guard let deadline, deadline > Date() else { dismiss(); return }
        guard self.deadline != deadline else { return }
        dismiss()
        guard let screen = Self.frontmostWindowScreen() else { return }
        let bounds = screen.visibleFrame
        let width = min(460, bounds.width - 28)
        let height: CGFloat = 176
        let frame = NSRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false, screen: screen)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.hasShadow = true
        panel.isMovable = false
        panel.animationBehavior = .none
        panel.contentView = ExtensionNoticeHostingView(rootView: BrowserExtensionNoticeContent(
            deadline: deadline,
            accept: { [weak self] in
                guard Date() < deadline else { return }
                accept(deadline)
                self?.dismiss()
            }
        ))
        self.panel = panel
        self.deadline = deadline
        panel.setFrame(frame, display: true)
        // Setting isFloatingPanel also sets the level. Override it last so the
        // prompt stays above a full-screen browser but below screen breaks.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1)
        panel.orderFrontRegardless()
        logger.info("Presented social time extension offer")
        dismissal = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)))
            if !Task.isCancelled { self?.dismiss() }
        }
    }

    fileprivate static func frontmostWindowScreen() -> NSScreen? {
        let screens = NSScreen.screens
        // Use window ownership/bounds only. The pointer can be sitting on
        // another monitor while the user is watching a full-screen browser.
        if let front = NSWorkspace.shared.frontmostApplication,
           let main = screens.first,
           let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] {
            for window in windows where (window[kCGWindowOwnerPID as String] as? Int) == Int(front.processIdentifier)
                && (window[kCGWindowLayer as String] as? Int) == 0 {
                guard let raw = window[kCGWindowBounds as String] as? NSDictionary,
                      let rect = CGRect(dictionaryRepresentation: raw as CFDictionary),
                      rect.width >= 120, rect.height >= 100 else { continue }
                let center = CGPoint(x: rect.midX, y: main.frame.maxY - rect.midY)
                if let screen = screens.first(where: { $0.frame.contains(center) }) { return screen }
            }
        }
        return screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
    }

    private func dismiss() {
        dismissal?.cancel()
        dismissal = nil
        panel?.orderOut(nil)
        panel = nil
        deadline = nil
    }
}

/// Keep the browser/app frontmost so consent can be checked against the same target.
@MainActor
final class EntertainmentChoiceNotice {
    private let logger = Logger(subsystem: "com.mtbishmam.refocus", category: "WebsiteLimits")
    private var panel: NSPanel?
    private var offerID: UUID?

    func update(_ offer: RefocusPlusPolicy.EntertainmentOffer?, answer: @escaping @MainActor (UUID, Bool) -> Void) {
        guard let offer, offer.deadline > Date() else { dismiss(); return }
        guard offerID != offer.id else { return }
        dismiss()
        guard let screen = BrowserExtensionNotice.frontmostWindowScreen() else { return }
        let bounds = screen.visibleFrame
        let width = min(480, bounds.width - 28)
        let height: CGFloat = offer.title == nil ? 192 : 232
        let rect = NSRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)
        let window = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false, screen: screen)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.isFloatingPanel = true
        window.becomesKeyOnlyIfNeeded = true
        window.hidesOnDeactivate = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.appearance = NSAppearance(named: .darkAqua)
        window.hasShadow = true
        window.isMovable = false
        window.animationBehavior = .none
        window.contentView = ExtensionNoticeHostingView(rootView: EntertainmentChoiceContent(offer: offer) { [weak self] start in
            guard Date() < offer.deadline else { self?.dismiss(); return }
            // Keep the receipt so another publish of this offer doesn't reopen it.
            self?.panel?.orderOut(nil)
            self?.panel = nil
            answer(offer.id, start)
        })
        panel = window
        offerID = offer.id
        window.setFrame(rect, display: true)
        window.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1)
        window.orderFrontRegardless()
        logger.info("Presented entertainment choice")
    }

    func dismiss() {
        panel?.orderOut(nil)
        panel = nil
        offerID = nil
    }
}

private struct EntertainmentChoiceContent: View {
    let offer: RefocusPlusPolicy.EntertainmentOffer
    let answer: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Start entertainment?", systemImage: "play.rectangle")
                .font(.title2.bold()).foregroundStyle(.orange)
            if let title = offer.title {
                Text(title).font(.callout.weight(.medium)).lineLimit(2)
            }
            Text(offer.supportsHourly
                 ? "Start the six-hour session for \(offer.site), or stay on your hourly website limit."
                 : "Start the six-hour entertainment session for Stremio?")
                .foregroundStyle(.secondary)
            HStack {
                TimelineView(.periodic(from: .now, by: 1)) { timeline in
                    Text("\(max(0, Int(ceil(offer.deadline.timeIntervalSince(timeline.date)))))s")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer()
                Button(offer.supportsHourly ? "Use Hourly Limit" : "Not Now") { answer(false) }
                    .buttonStyle(.bordered)
                Button("Start Entertainment") { answer(true) }
                    .buttonStyle(.borderedProminent).tint(.orange)
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .preferredColorScheme(.dark)
        .background(Color(red: 0.105, green: 0.11, blue: 0.13), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.orange, lineWidth: 2))
    }
}

private final class ExtensionNoticeHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct BrowserExtensionNoticeContent: View {
    let deadline: Date
    let accept: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Website time is up", systemImage: "exclamationmark.circle.fill")
                .font(.title2.bold())
                .foregroundStyle(.orange)
            Text("Use an extension to keep this tab open.")
                .foregroundStyle(.secondary)
            HStack(spacing: 18) {
                TimelineView(.periodic(from: .now, by: 0.25)) { timeline in
                    let seconds = max(0, Int(ceil(deadline.timeIntervalSince(timeline.date))))
                    Text("Tab closes in \(seconds)s")
                        .font(.headline).monospacedDigit()
                }
                Spacer(minLength: 0)
                Button("+5m", action: accept)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .font(.title3.bold())
                    .tint(.orange)
                    .accessibilityLabel("Add five minutes to the social limit")
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .preferredColorScheme(.dark)
        .background(Color(red: 0.105, green: 0.11, blue: 0.13), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.orange, lineWidth: 2))
    }
}
