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
    private(set) var mode: ReFocusOverlayMode?

    init() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.panels.isEmpty, let model = self.model, let mode = self.mode else { return }
                self.buildPanels(model: model, mode: mode)
                self.focusBreakPrompt()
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

    func showBreak(model: AppModel) {
        guard model.screenBreakGate != nil else { return }
        show(model: model, mode: .screenBreak)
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
        self.model = model
        self.mode = mode
        NSApp.presentationOptions = [.hideDock, .hideMenuBar, .disableProcessSwitching]
        buildPanels(model: model, mode: mode)
        bringPanelsToFront()
        focusBreakPrompt()
    }

    func hide() {
        panels.forEach { $0.orderOut(nil) }
        panels.removeAll()
        NSApp.presentationOptions = savedPresentationOptions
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
            let panel = KeyablePanel(
                contentRect: screen.frame,
                // A non-activating panel can be ordered above another app's
                // full-screen Space without macOS switching back to the Space
                // that owns ReFocus's ordinary dashboard window.
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false,
                screen: screen
            )
            // Full-screen apps occupy their own Space. A level above the
            // standard screen-saver tier plus all-Spaces/full-screen-auxiliary
            // behavior keeps the blocker above those windows as Spaces change.
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.backgroundColor = .black
            panel.isOpaque = true
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.canHide = false
            panel.isMovable = false
            panel.isFloatingPanel = true
            panel.becomesKeyOnlyIfNeeded = mode != .screenBreak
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
                    BreakOverlayView()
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
            panel.contentView = NSHostingView(rootView: content)
            panel.setFrame(screen.frame, display: true)
            panel.orderFrontRegardless()
            return panel
        }
    }

    private func bringPanelsToFront() {
        for panel in panels {
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
            panel.orderFrontRegardless()
        }
        // Do not call NSApp.activate here. A regular app activation can leave
        // the user's full-screen Space before the all-Spaces panel is shown.
        // Reordering an existing break panel must not interrupt its editor or
        // take focus back from Quick Note.
        if mode != .screenBreak && NSApp.isActive { panels.first?.makeKeyAndOrderFront(nil) }
    }

    private func focusBreakPrompt() {
        guard mode == .screenBreak, let gate = model?.screenBreakGate, gate.dismissAt == nil else { return }
        let pointer = NSEvent.mouseLocation
        let panel = panels.first { $0.frame.contains(pointer) } ?? panels.first
        panel?.makeKey()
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
