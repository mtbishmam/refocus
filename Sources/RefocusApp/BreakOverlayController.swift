import AppKit
import SwiftUI

enum ReFocusOverlayMode {
    case planningGate
    case rest
    case screenBreak
}

@MainActor
final class BreakOverlayController {
    private var panels: [NSPanel] = []
    private var model: AppModel?
    private var savedPresentationOptions: NSApplication.PresentationOptions = []
    private var screenObserver: NSObjectProtocol?
    private var spaceObserver: NSObjectProtocol?
    private var applicationObserver: NSObjectProtocol?
    private var breakDraft = ScreenBreakDraft()
    private(set) var mode: ReFocusOverlayMode?

    init() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.panels.isEmpty, let model = self.model, let mode = self.mode else { return }
                let restoreBreakFocus = NSApp.isActive && NSApp.keyWindow is ScreenBreakPanel
                self.buildPanels(model: model, mode: mode)
                if restoreBreakFocus { self.focusBreakPrompt(automatic: true) }
            }
        }
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.panels.isEmpty, let model = self.model, let mode = self.mode else { return }
                // Keep the active editor and its draft attached while moving
                // between Spaces. Rest and planning can rebuild their panels.
                if mode != .screenBreak { self.buildPanels(model: model, mode: mode) }
                self.reassertPanelsAcrossSpaces()
            }
        }
        applicationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // Entering full screen or activating another app can reorder its
            // Space after the break has already begun. Reassert without
            // activating ReFocus, which would pull the user back to the
            // dashboard's Space instead of covering the current one.
            Task { @MainActor in self?.reassertPanelsAcrossSpaces() }
        }
    }

    deinit {
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
        if let applicationObserver { NSWorkspace.shared.notificationCenter.removeObserver(applicationObserver) }
    }

    func showPlanning(model: AppModel) {
        show(model: model, mode: .planningGate)
    }

    func focusPlanningPrompt() {
        guard mode == .planningGate else { return }
        NSApp.activate(ignoringOtherApps: true)
        panels.first?.makeKeyAndOrderFront(nil)
    }

    func showBreak(model: AppModel) {
        guard model.screenBreakGate != nil else { return }
        show(model: model, mode: .screenBreak)
    }

    @discardableResult
    func focusBreakPrompt(automatic: Bool = false) -> Bool {
        guard mode == .screenBreak, let gate = model?.screenBreakGate, gate.dismissAt == nil,
              let panel = (panels.first { $0.frame.contains(NSEvent.mouseLocation) } ?? panels.first)
                as? ScreenBreakPanel else { return false }
        panel.requestKeyboard(automatic: automatic)
        return true
    }

    func showRest(model: AppModel) {
        show(model: model, mode: .rest)
    }

    private func show(model: AppModel, mode: ReFocusOverlayMode) {
        if self.mode == mode, !panels.isEmpty {
            bringPanelsToFront()
            return
        }
        if panels.isEmpty { savedPresentationOptions = NSApp.presentationOptions }
        if mode == .screenBreak { breakDraft = ScreenBreakDraft() }
        self.model = model
        self.mode = mode
        // Keep normal app switching and Force Quit available as recovery
        // paths. The overlay is still always-on-top and spans Spaces, but it
        // must never make the Mac feel trapped if its content stops responding.
        NSApp.presentationOptions = [.hideDock, .hideMenuBar]
        buildPanels(model: model, mode: mode)
        bringPanelsToFront()
        focusBreakPrompt(automatic: true)
    }

    func hide() {
        panels.forEach { $0.orderOut(nil) }
        panels.removeAll()
        if mode != nil { NSApp.presentationOptions = savedPresentationOptions }
        model = nil
        mode = nil
    }

    private func buildPanels(model: AppModel, mode: ReFocusOverlayMode) {
        panels.forEach { $0.orderOut(nil) }
        let primaryScreen = NSScreen.main ?? NSScreen.screens.first
        let orderedScreens = NSScreen.screens.sorted { left, right in
            left == primaryScreen && right != primaryScreen
        }
        panels = orderedScreens.map { screen in
            let activating = mode == .screenBreak
            let styleMask: NSWindow.StyleMask = activating
                ? [.borderless]
                : [.borderless, .nonactivatingPanel]
            let panel: NSPanel
            if activating {
                let breakPanel = ScreenBreakPanel(contentRect: screen.frame, styleMask: styleMask,
                                                  backing: .buffered, defer: false, screen: screen)
                breakPanel.needsAnswer = { [weak model] in
                    guard let gate = model?.screenBreakGate else { return false }
                    return gate.dismissAt == nil
                }
                panel = breakPanel
            } else {
                panel = KeyablePanel(contentRect: screen.frame, styleMask: styleMask,
                                     backing: .buffered, defer: false, screen: screen)
            }
            // Full-screen apps occupy their own Space. A level above the
            // standard screen-saver tier plus all-Spaces/full-screen-auxiliary
            // behavior keeps the blocker above those windows as Spaces change.
            panel.level = overlayLevel
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.backgroundColor = .black
            panel.isOpaque = true
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.canHide = false
            panel.isMovable = false
            panel.isFloatingPanel = !activating
            panel.becomesKeyOnlyIfNeeded = !activating
            panel.animationBehavior = .none
            panel.isReleasedWhenClosed = false
            let isPrimary = screen == primaryScreen
            let content: AnyView
            switch mode {
            case .planningGate:
                content = AnyView(
                    PlanningGateOverlayView(isPrimary: isPrimary, clock: model.clockDisplay)
                        .environmentObject(model)
                        .preferredColorScheme(.dark)
                )
            case .screenBreak:
                content = AnyView(
                    BreakOverlayView(draft: breakDraft, focusAnswer: { [weak panel] in
                        (panel as? ScreenBreakPanel)?.requestKeyboard()
                    })
                        .environmentObject(model)
                        .preferredColorScheme(.dark)
                )
            case .rest:
                content = AnyView(
                    RestGateOverlayView(isPrimary: isPrimary)
                        .environmentObject(model)
                        .preferredColorScheme(.dark)
                )
            }
            if mode == .planningGate || activating {
                panel.contentView = OverlayHostingView(rootView: content)
            } else {
                panel.contentView = NSHostingView(rootView: content)
            }
            panel.setFrame(screen.frame, display: true)
            panel.orderFrontRegardless()
            return panel
        }
    }

    private func bringPanelsToFront() {
        for panel in panels {
            panel.level = overlayLevel
            panel.orderFrontRegardless()
        }
        // Screen-break activation is handled when first shown and by normal
        // AppKit click activation. Reordering an existing panel must not steal
        // focus from Quick Note or an editor.
        if mode != .screenBreak && NSApp.isActive { panels.first?.makeKeyAndOrderFront(nil) }
    }

    private var overlayLevel: NSWindow.Level {
        // Keep Quick Note above regular breaks.
        NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
    }

    private func reassertPanelsAcrossSpaces() {
        guard !panels.isEmpty else { return }
        bringPanelsToFront()
        // macOS completes a full-screen Space reorder asynchronously. Two
        // short, non-blocking pulses keep the blocker above the destination
        // app after that transition settles.
        for delay in [0.12, 0.45] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                Task { @MainActor in self?.bringPanelsToFront() }
            }
        }
    }
}

private final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
