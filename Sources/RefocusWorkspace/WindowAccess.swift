import AppKit
import ApplicationServices
import RefocusCore
import WorkspaceSpaces

enum WindowAccess {
    struct Window {
        let element: AXUIElement?
        let state: WorkspaceWindow
    }

    struct ServerWindow {
        let owner: pid_t
        let id: UInt32
        let frame: CGRect
        let onscreen: Bool
    }

    static func serverInventory(for owners: Set<pid_t>) -> [ServerWindow] {
        guard !owners.isEmpty else { return [] }
        let rows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return rows.compactMap { row in
            guard let owner = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, owners.contains(owner),
                  (row[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let id = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value, id != 0,
                  (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0 > 0,
                  let bounds = row[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = bounds["X"], let y = bounds["Y"], let width = bounds["Width"], let height = bounds["Height"],
                  width >= 120, height >= 80 else { return nil }
            let frame = CGRect(x: x, y: y, width: width, height: height)
            guard WorkspacePolicy.validFrame(frame) else { return nil }
            return ServerWindow(owner: owner, id: id, frame: frame, onscreen: row[kCGWindowIsOnscreen as String] as? Bool ?? false)
        }
    }

    static func attribute<T>(_ element: AXUIElement, _ key: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value as? T
    }

    static func serverFrame(id: UInt32, pid: pid_t) -> CGRect? {
        serverInventory(for: [pid]).first { $0.id == id }?.frame
    }

    private static func geometry<T>(_ element: AXUIElement, _ key: String, _ type: AXValueType, into value: inout T) -> Bool {
        guard let raw: CFTypeRef = attribute(element, key), CFGetTypeID(raw) == AXValueGetTypeID() else { return false }
        return withUnsafeMutablePointer(to: &value) { AXValueGetValue(raw as! AXValue, type, $0) }
    }

    static func windows(
        pid: pid_t, displays: [WorkspaceDisplay], topology: [WorkspaceSpaceDisplay], inventory: [ServerWindow]
    ) -> [Window]? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.45)
        let elements: [AXUIElement]? = attribute(app, kAXWindowsAttribute)
        let focused: AXUIElement? = attribute(app, kAXFocusedWindowAttribute)
        let accessible: [Window] = (elements ?? []).prefix(128).enumerated().compactMap { index, element in
            AXUIElementSetMessagingTimeout(element, 0.35)
            let subrole: String? = attribute(element, kAXSubroleAttribute)
            guard subrole == nil || subrole == kAXStandardWindowSubrole else { return nil }
            guard let frame = frame(of: element) else { return nil }
            let systemID = RFWorkspaceWindowID(element)
            var state = WorkspaceWindow(systemID: systemID == 0 ? nil : systemID,
                identifier: attribute(element, kAXIdentifierAttribute), title: attribute(element, kAXTitleAttribute) ?? "",
                document: localFile(attribute(element, kAXDocumentAttribute))?.absoluteString,
                frame: frame, displayID: displayID(for: frame, on: displays), ordinal: index)
            state.spaces = topology.isEmpty ? [] : SpacesAccess.membership(systemID)
            state.minimized = attribute(element, kAXMinimizedAttribute) ?? false
            state.fullscreen = attribute(element, "AXFullScreen") ?? false
            state.focused = focused.map { CFEqual(element, $0) } ?? false
            return Window(element: element, state: state)
        }
        let seen = Set(accessible.compactMap { $0.state.systemID })
        let visibleSpaces = Set(topology.compactMap(\.active))
        let desktops = Set(topology.flatMap(\.orderedSpaces).filter { $0.kind == 0 }.map(\.id))
        let background: [Window] = inventory.filter { $0.owner == pid && !$0.onscreen && !seen.contains($0.id) }
            .sorted { $0.id < $1.id }.prefix(128).enumerated().compactMap { index, window in
                let spaces = SpacesAccess.membership(window.id)
                guard spaces.count == 1, let desktop = spaces.first,
                      desktops.contains(desktop), !visibleSpaces.contains(desktop) else { return nil }
                var state = WorkspaceWindow(systemID: window.id, frame: window.frame,
                    displayID: displayID(for: window.frame, on: displays), ordinal: index)
                state.spaces = spaces
                state.desktopMetadataOnly = true
                return Window(element: nil, state: state)
            }
        return elements == nil && background.isEmpty ? nil : accessible + background
    }

    private static func displayID(for frame: CGRect, on displays: [WorkspaceDisplay]) -> String? {
        displays.max { overlap(frame, $0.usableFrame) < overlap(frame, $1.usableFrame) }?.id
    }

    static func localFile(_ raw: String?) -> URL? {
        guard let raw else { return nil }
        if raw.hasPrefix("/") { return URL(fileURLWithPath: raw).standardizedFileURL }
        guard let url = URL(string: raw), url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost",
              url.path.hasPrefix("/") else { return nil }
        return url.standardizedFileURL
    }

    static func owns(_ id: UInt32, pid: pid_t, element: AXUIElement?) -> Bool {
        if let element {
            var owner: pid_t = 0
            return RFWorkspaceWindowID(element) == id
                && AXUIElementGetPid(element, &owner) == .success && owner == pid
        }
        return serverInventory(for: [pid]).contains { $0.id == id }
    }

    static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let intersection = a.intersection(b)
        return intersection.isNull ? 0 : intersection.width * intersection.height
    }

    static func set<T>(_ element: AXUIElement, _ key: String, _ value: T, type: AXValueType) {
        var value = value
        if let ax = withUnsafePointer(to: &value, { AXValueCreate(type, $0) }) {
            AXUIElementSetAttributeValue(element, key as CFString, ax)
        }
    }

    @discardableResult static func flag(_ element: AXUIElement, _ key: String, _ value: Bool) -> Bool {
        AXUIElementSetAttributeValue(element, key as CFString, value ? kCFBooleanTrue : kCFBooleanFalse) == .success
    }

    static func frame(of element: AXUIElement) -> CGRect? {
        var point = CGPoint.zero
        var size = CGSize.zero
        guard geometry(element, kAXPositionAttribute, .cgPoint, into: &point),
              geometry(element, kAXSizeAttribute, .cgSize, into: &size) else { return nil }
        let frame = CGRect(origin: point, size: size)
        return WorkspacePolicy.validFrame(frame) ? frame : nil
    }

    static func place(_ window: Window, frame expected: CGRect) async -> Bool {
        guard let element = window.element, WorkspacePolicy.validFrame(expected) else { return false }
        for attempt in 0..<3 {
            let current = frame(of: element)
            if let current, WorkspacePolicy.matchesRestoredFrame(current, expected) { return true }
            // Moving first on a retry helps when the previous position or a
            // display edge prevented the requested size from taking effect.
            if attempt > 0 { set(element, kAXPositionAttribute, expected.origin, type: .cgPoint) }
            if current?.size != expected.size { set(element, kAXSizeAttribute, expected.size, type: .cgSize) }
            set(element, kAXPositionAttribute, expected.origin, type: .cgPoint)
            try? await Task.sleep(for: .milliseconds(140))
        }
        return frame(of: element).map { WorkspacePolicy.matchesRestoredFrame($0, expected) } ?? false
    }
}

enum SpacesAccess {
    static func snapshot() -> [WorkspaceSpaceDisplay] {
        (RFWorkspaceCopyDisplays() as? [[String: Any]] ?? []).compactMap { row in
            guard let display = row["Display Identifier"] as? String, let spaces = row["Spaces"] as? [[String: Any]] else { return nil }
            let current = row["Current Space"] as? [String: Any]
            return WorkspaceSpaceDisplay(id: display, active: current.flatMap(spaceID), orderedSpaces: spaces.compactMap {
                guard let id = spaceID($0), let kind = ($0["type"] as? NSNumber)?.intValue else { return nil }
                return WorkspaceSpace(id: id, uuid: $0["uuid"] as? String, kind: kind)
            })
        }
    }

    private static func spaceID(_ row: [String: Any]) -> UInt64? {
        (row["ManagedSpaceID"] as? NSNumber)?.uint64Value
            ?? (row["ManagedSpaceID"] as? String).flatMap(UInt64.init)
            ?? (row["id64"] as? NSNumber)?.uint64Value
    }

    static func membership(_ window: UInt32) -> [UInt64] {
        (RFWorkspaceCopyWindowSpaces(window) as? [NSNumber] ?? []).map(\.uint64Value)
    }

    static func move(_ window: WindowAccess.Window, pid: pid_t, to space: UInt64) async -> Bool {
        guard let id = window.state.systemID, WindowAccess.owns(id, pid: pid, element: window.element) else { return false }
        let present = membership(id)
        if present == [space] { return true }
        // Never pull a sticky window or a fullscreen/tiled window out of a Space.
        let desktops = snapshot().flatMap(\.orderedSpaces).filter { $0.kind == 0 }.map(\.id)
        guard present.count == 1, let origin = present.first, desktops.contains(origin), desktops.contains(space),
              await MainActor.run(body: { RFWorkspaceRequestMove(id, space) }) else { return false }
        for _ in 0..<10 {
            try? await Task.sleep(for: .milliseconds(80))
            if membership(id) == [space] { return true }
        }
        return false
    }

    @MainActor static func displays() -> [WorkspaceDisplay] {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        return NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else { return nil }
            let rect = screen.visibleFrame
            return WorkspaceDisplay(id: CFUUIDCreateString(nil, uuid) as String,
                usableFrame: CGRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height))
        }
    }
}
