import AppKit
import SwiftUI

/// An activating window, even though ReFocus launches as a menu-bar agent.
/// Raising a window above the current Space is not the same as making it key.
@MainActor
final class ScreenBreakPanel: NSPanel {
    // A click can arrive while AppKit is still switching apps or Spaces.
    var needsAnswer: () -> Bool = { false }
    weak var answerField: NSTextField?
    private var focusRetry: Task<Void, Never>?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, !NSApp.isActive || !isKeyWindow || (needsAnswer() && !hasAnswerEditor) {
            requestKeyboard()
        }
        // Deliver the original click, including on recovery/quit controls.
        super.sendEvent(event)
    }

    func requestKeyboard(automatic: Bool = false) {
        // In particular, do not interrupt the higher-level Quick Note editor.
        if automatic, let key = NSApp.keyWindow, key.level > level { return }
        focusRetry?.cancel()
        let frontmostAtRequest = NSWorkspace.shared.frontmostApplication?.processIdentifier
        takeKeyboard()
        guard needsAnswer(), !hasAnswerEditor else { return }

        focusRetry = Task { @MainActor [weak self] in
            for delay in [40, 110, 200, 300] {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                guard let self, self.isVisible, self.needsAnswer(), !self.hasAnswerEditor else { return }
                // Stop if the user switched apps, or another ReFocus window
                // took focus. Never fight the user or run a per-tick focus loop.
                if let key = NSApp.keyWindow, key !== self { return }
                let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
                guard frontmost == frontmostAtRequest || frontmost == NSRunningApplication.current.processIdentifier
                else { return }
                self.takeKeyboard()
            }
        }
    }

    override func orderOut(_ sender: Any?) {
        focusRetry?.cancel()
        super.orderOut(sender)
    }

    override func becomeKey() {
        super.becomeKey()
        // Wait until the window server has committed the key-window change.
        DispatchQueue.main.async { [weak self] in self?.installAnswerEditor() }
    }

    override func resignKey() {
        focusRetry?.cancel()
        super.resignKey()
    }

    func installAnswerEditor() {
        guard isKeyWindow, needsAnswer(), let answerField, answerField.window === self,
              !hasAnswerEditor else { return }
        makeFirstResponder(answerField)
    }

    private var hasAnswerEditor: Bool {
        guard NSApp.isActive, isKeyWindow, let editor = answerField?.currentEditor() else { return false }
        return firstResponder === editor
    }

    private func takeKeyboard() {
        guard isVisible else { return }
        if NSApp.isHidden { NSApp.unhide(nil) }
        if !isKeyWindow { makeKeyAndOrderFront(nil) }
        if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
        if !isKeyWindow { makeKeyAndOrderFront(nil) }
        installAnswerEditor()
    }
}

final class OverlayHostingView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct ScreenBreakAnswerField: NSViewRepresentable {
    @Binding var text: String
    var placeholder = "Name the one thing you want to make progress on"
    var accessibilityLabel = "What is the one thing today?"
    var submit: (String) -> Void

    func makeNSView(context: Context) -> NSTextField {
        let field = AnswerTextField(string: text)
        field.placeholderString = placeholder
        field.setAccessibilityLabel(accessibilityLabel)
        field.font = .systemFont(ofSize: 18)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        (field.cell as? NSTextFieldCell)?.sendsActionOnEndEditing = false
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.submitAnswer(_:))
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.currentEditor() == nil, field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: ScreenBreakAnswerField

        init(parent: ScreenBreakAnswerField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        @objc func submitAnswer(_ field: NSTextField) {
            parent.submit(field.stringValue)
        }
    }

    private final class AnswerTextField: NSTextField {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var needsPanelToBecomeKey: Bool { true }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if let panel = window as? ScreenBreakPanel, panel.answerField === self {
                panel.answerField = nil
                if panel.initialFirstResponder === self { panel.initialFirstResponder = nil }
            } else {
                NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: window)
            }
            super.viewWillMove(toWindow: newWindow)
            if let newWindow, !(newWindow is ScreenBreakPanel) {
                NotificationCenter.default.addObserver(self, selector: #selector(windowBecameKey(_:)),
                                                       name: NSWindow.didBecomeKeyNotification, object: newWindow)
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.initialFirstResponder = self
            if let panel = window as? ScreenBreakPanel {
                panel.answerField = self
                DispatchQueue.main.async { [weak panel] in panel?.installAnswerEditor() }
            } else {
                focusAnswer()
            }
        }

        @objc private func windowBecameKey(_ notification: Notification) {
            focusAnswer()
        }

        private func focusAnswer() {
            // SwiftUI attaches the field before the panel is ordered onscreen.
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window, window.isKeyWindow else { return }
                if let editor = self.currentEditor(), window.firstResponder === editor { return }
                window.makeFirstResponder(self)
            }
        }
    }
}
