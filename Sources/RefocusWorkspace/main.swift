import AppKit
import WorkspaceSpaces

@MainActor
func startWorkspace() {
    let args = CommandLine.arguments
    if args.contains("--spaces-probe") {
        let displays = SpacesAccess.snapshot()
        print("Managed displays: \(displays.count); Spaces per display: \(displays.map { $0.orderedSpaces.count }); move interface available: \(RFWorkspaceCanMove())")
    } else if args.contains("--scripts-check") {
        let valid = ChromiumWorkspace.checkScripts()
        print("Brave and Chrome AppleScript dictionaries: \(valid ? "compiled" : "compile failed")")
        exit(valid ? EXIT_SUCCESS : EXIT_FAILURE)
    } else if args.contains("--spaces-fixture") {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let window = NSWindow(contentRect: NSRect(x: 60, y: 100, width: 170, height: 100),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Workspace test fixture"
        window.orderFrontRegardless()
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        print(window.windowNumber)
        fflush(stdout)
        // Hard ceiling even if the probe process exits early.
        RunLoop.current.run(until: Date().addingTimeInterval(5))
        window.orderOut(nil)
    } else if args.contains("--spaces-move-probe") {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        guard let display = SpacesAccess.snapshot().first(where: { $0.orderedSpaces.filter { $0.kind == 0 }.count > 1 }),
              let target = display.orderedSpaces.first(where: { $0.kind == 0 && $0.id != display.active }) else {
            print("Move probe skipped: two existing Desktops are needed on one display.")
            return
        }
        let fixture = Process()
        let pipe = Pipe()
        fixture.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        fixture.arguments = ["--spaces-fixture"]
        fixture.standardOutput = pipe
        do { try fixture.run() } catch { print("Could not launch the test fixture."); exit(EXIT_FAILURE) }
        let idText = String(decoding: pipe.fileHandleForReading.availableData, as: UTF8.self)
        let id = UInt32(idText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        let before = SpacesAccess.membership(id)
        let attempted = !before.isEmpty && !before.contains(target.id) && RFWorkspaceRequestMove(id, target.id)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        let verified = attempted && SpacesAccess.membership(id) == [target.id]
        if fixture.isRunning { fixture.terminate() }
        fixture.waitUntilExit()
        print("Fixture window membership: \(!before.isEmpty); cross-process Desktop move verified: \(verified)")
        exit(verified ? EXIT_SUCCESS : EXIT_FAILURE)
    } else {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = WorkspaceDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

MainActor.assumeIsolated { startWorkspace() }
