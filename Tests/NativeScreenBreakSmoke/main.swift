import AppKit
import SwiftUI

// Run in a logged-in desktop session. Uses the real panel, hosting view and
// answer field, but no ReFocus model, database, preferences, or break skips.
@MainActor
private final class ScreenBreakSmoke: NSObject, NSApplicationDelegate {
    private var draft = ""
    private var answers: [String] = []
    private var needsAnswer = true

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in await run() }
    }

    private func run() async {
        let previousApp = NSWorkspace.shared.frontmostApplication
        let dashboard = NSPanel(contentRect: NSRect(x: 120, y: 120, width: 340, height: 120),
                                styleMask: [.titled], backing: .buffered, defer: false)
        dashboard.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        for index in 1...2 {
            draft = ""
            needsAnswer = true
            let panel = makePanel()
            panel.requestKeyboard()
            await checkEditor(panel, "break \(index) initial opening")
            sendKey("a", code: 0, to: panel)
            expect(draft == "a", "initial keystroke reached the answer")

            let quickNote = NSPanel(contentRect: dashboard.frame, styleMask: [.titled],
                                    backing: .buffered, defer: false)
            quickNote.level = NSWindow.Level(rawValue: panel.level.rawValue + 1)
            quickNote.makeKeyAndOrderFront(nil)
            panel.requestKeyboard(automatic: true)
            expect(quickNote.isKeyWindow, "automatic focus must not steal from the higher Quick Note panel")
            quickNote.orderOut(nil)

            // Simulate ReFocus's dashboard taking the key window while the
            // overlay remains visible, then click the overlay's empty area.
            dashboard.makeKeyAndOrderFront(nil)
            expect(dashboard.isKeyWindow, "dashboard owns keyboard before recovery")
            if index == 2 {
                if let previousApp, previousApp.processIdentifier != getpid() {
                    previousApp.activate(options: [.activateIgnoringOtherApps])
                } else {
                    NSApp.deactivate()
                }
                for _ in 0..<40 where NSApp.isActive {
                    try? await Task.sleep(for: .milliseconds(25))
                }
                expect(!NSApp.isActive && panel.isVisible,
                       "inactive app still has a visible overlay (active=\(NSApp.isActive), visible=\(panel.isVisible))")
            }
            let click = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 12, y: 12),
                                           modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: panel.windowNumber, context: nil,
                                           eventNumber: 0, clickCount: 1, pressure: 1)!
            panel.sendEvent(click)
            await checkEditor(panel, "break \(index) background click")
            let editor = panel.answerField!.currentEditor()!
            expect(editor.string == "a", "reacquisition retains the draft")
            editor.selectedRange = NSRange(location: 1, length: 0)
            // Same operation used to keep the panel visible on Space changes.
            panel.orderFrontRegardless()
            sendKey("b", code: 11, to: panel)
            sendKey("\r", code: 36, to: panel)
            expect(answers == Array(repeating: "ab", count: index), "Return submitted only the intended draft")
            panel.orderOut(nil)
            dashboard.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(750))
            expect(dashboard.isKeyWindow, "closed prompt did not reclaim focus")
        }
        print("Native screen-break smoke passed: two real AppKit editors, background-click reactivation, draft retention, Return, Quick Note priority, and no stale retry")
        exit(0)
    }

    private func makePanel() -> ScreenBreakPanel {
        let panel = ScreenBreakPanel(contentRect: NSRect(x: 140, y: 170, width: 540, height: 220),
                                     styleMask: [.borderless], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.isReleasedWhenClosed = false
        panel.needsAnswer = { [weak self] in self?.needsAnswer == true }
        panel.contentView = OverlayHostingView(rootView: AnyView(
            ScreenBreakAnswerField(text: Binding(get: { self.draft }, set: { self.draft = $0 })) {
                self.answers.append($0)
                self.needsAnswer = false
            }
            .frame(height: 28)
            .padding(30)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.gray)
        ))
        panel.orderFrontRegardless()
        return panel
    }

    private func checkEditor(_ panel: ScreenBreakPanel, _ label: String) async {
        for _ in 0..<40 {
            if NSApp.isActive, panel.isKeyWindow, let editor = panel.answerField?.currentEditor(),
               panel.firstResponder === editor { return }
            try? await Task.sleep(for: .milliseconds(25))
        }
        expect(false, "\(label) has no active field editor (active=\(NSApp.isActive), key=\(panel.isKeyWindow))")
    }

    private func sendKey(_ character: String, code: UInt16, to panel: ScreenBreakPanel) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                     timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                     context: nil, characters: character, charactersIgnoringModifiers: character,
                                     isARepeat: false, keyCode: code)!
        NSApp.sendEvent(event)
    }

    private func expect(_ success: @autoclosure () -> Bool, _ label: String) {
        guard success() else {
            fputs("FAIL: \(label)\n", stderr)
            exit(1)
        }
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let smoke = ScreenBreakSmoke()
    app.delegate = smoke
    withExtendedLifetime(smoke) { app.run() }
}
