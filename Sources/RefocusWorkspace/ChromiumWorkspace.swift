import AppKit
import RefocusCore

enum ChromiumWorkspace {
    static let ids = ["com.brave.Browser", "com.google.Chrome"]

    static func capture(_ bundleID: String, displays: [WorkspaceDisplay]) throws -> [WorkspaceBrowserWindow] {
        let output = try run(bundleID, body: scan)
        return output.split(separator: "\u{1e}").prefix(80).compactMap { row in
            let values = row.split(separator: "\u{1f}", omittingEmptySubsequences: false)
            guard values.count >= 7, let id = Int(values[0]),
                  let x = Double(values[1]), let y = Double(values[2]),
                  let right = Double(values[3]), let bottom = Double(values[4]), let active = Int(values[5]) else { return nil }
            let frame = CGRect(x: x, y: y, width: right - x, height: bottom - y)
            guard WorkspacePolicy.validFrame(frame) else { return nil }
            let display = displays.max { WindowAccess.overlap(frame, $0.usableFrame) < WindowAccess.overlap(frame, $1.usableFrame) }
            let raw = Array(values.dropFirst(7).prefix(1000))
            let urls = raw.compactMap { WorkspacePolicy.browserURL(String($0)) }
            let window = WorkspaceWindow(frame: frame, displayID: display?.id, ordinal: 0)
            var result = WorkspaceBrowserWindow(id: id, window: window, urls: urls,
                activeURL: raw.indices.contains(active - 1) ? WorkspacePolicy.browserURL(String(raw[active - 1])) : nil)
            result.window.minimized = values[6] == "true"
            return result
        }
    }

    static func restore(_ bundleID: String, saved: [WorkspaceBrowserWindow], oldDisplays: [WorkspaceDisplay], displays: [WorkspaceDisplay]) throws -> Int {
        let live = try capture(bundleID, displays: displays)
        var known = Set(live.flatMap(\.urls))
        var available = Set(live.indices)
        var changed = 0
        for item in saved where !item.urls.isEmpty {
            let urls = Set(item.urls.compactMap(WorkspacePolicy.browserURL))
            let best = available.sorted().max {
                urls.intersection(live[$0].urls).count < urls.intersection(live[$1].urls).count
            }
            let match = best.flatMap { urls.isDisjoint(with: live[$0].urls) ? nil : $0 }
            if let match { available.remove(match) }
            let missing = WorkspacePolicy.missingBrowserURLs(item.urls, existing: known)
            guard !missing.isEmpty else { continue } // Leave native-restored windows and tabs alone.
            let frame = WorkspacePolicy.destinationFrame(for: item.window, previous: oldDisplays, current: displays)
            let openTabs = missing.map { "make new tab at end of tabs of targetWindow with properties {URL:\(literal($0))}" }.joined(separator: "\n")
            let prepare: String
            if let match {
                prepare = "set targetWindow to window id \(live[match].id)\nif mode of targetWindow is not \"normal\" then error \"Browser window changed\""
            } else {
                let bounds = [frame.minX, frame.minY, frame.maxX, frame.maxY].map { String(Int($0.rounded())) }.joined(separator: ", ")
                prepare = """
                set targetWindow to make new window
                set bounds of targetWindow to {\(bounds)}
                set URL of tab 1 of targetWindow to \(literal(missing[0]))
                """
            }
            let rest = match != nil ? openTabs : missing.dropFirst().map {
                "make new tab at end of tabs of targetWindow with properties {URL:\(literal($0))}"
            }.joined(separator: "\n")
            let selection = match == nil ? missing.firstIndex(of: item.activeURL ?? "").map { "set active tab index of targetWindow to \($0 + 1)" } ?? "" : ""
            let minimize = match == nil && item.window.minimized ? "set minimized of targetWindow to true" : ""
            _ = try run(bundleID, body: [prepare, rest, selection, minimize, "return \"ok\""].joined(separator: "\n"))
            known.formUnion(missing)
            changed += missing.count
        }
        return changed
    }

    private static let scan = """
    set outputText to ""
    set fs to ASCII character 31
    set rs to ASCII character 30
    repeat with w in every window
        if mode of w is "normal" then
            set b to bounds of w
            set outputText to outputText & (id of w as text) & fs & (item 1 of b as text) & fs & (item 2 of b as text) & fs & (item 3 of b as text) & fs & (item 4 of b as text) & fs & (active tab index of w as text) & fs & (minimized of w as text)
            repeat with u in (URL of every tab of w)
                if contents of u is missing value then
                    set outputText to outputText & fs
                else
                    set outputText to outputText & fs & (contents of u as text)
                end if
            end repeat
            set outputText to outputText & rs
        end if
    end repeat
    return outputText
    """

    private static func literal(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private static func source(_ id: String, _ body: String) -> String {
        "with timeout of 5 seconds\ntell application id \"\(id)\"\n\(body)\nend tell\nend timeout\n"
    }

    @MainActor static func checkScripts() -> Bool {
        ids.allSatisfy { id in
            var info: NSDictionary?
            return NSAppleScript(source: source(id, scan))?.compileAndReturnError(&info) == true
        }
    }

    private static func run(_ bundleID: String, body: String) throws -> String {
        guard ids.contains(bundleID), !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty else {
            throw BrowserFailure.unavailable
        }
        let command = Process()
        let input = Pipe(), output = Pipe()
        command.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        command.arguments = ["-"]
        command.standardInput = input
        command.standardOutput = output
        command.standardError = output
        try command.run()
        // Do not put URLs on the command line or retain script output on disk.
        let timer = DispatchWorkItem { if command.isRunning { command.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 15, execute: timer)
        defer { timer.cancel() }
        try input.fileHandleForWriting.write(contentsOf: Data(source(bundleID, body).utf8))
        try input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        command.waitUntilExit()
        guard command.terminationStatus == 0, data.count <= WorkspaceArchive.sizeLimit,
              let text = String(data: data, encoding: .utf8) else { throw BrowserFailure.automation }
        return text.trimmingCharacters(in: .newlines)
    }

    enum BrowserFailure: LocalizedError {
        case unavailable, automation
        var errorDescription: String? {
            switch self {
            case .unavailable: return "Browser not running."
            case .automation: return "Browser Automation was denied, timed out, or the browser changed."
            }
        }
    }
}
