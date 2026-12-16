import Foundation
import CoreGraphics

public struct WorkspaceDisplay: Codable, Equatable, Sendable {
    public let id: String
    public let usableFrame: CGRect
    public init(id: String, usableFrame: CGRect) { self.id = id; self.usableFrame = usableFrame }
}

public struct WorkspaceSpace: Codable, Equatable, Sendable {
    public let id: UInt64
    public let uuid: String?
    public let kind: Int
    public init(id: UInt64, uuid: String?, kind: Int) { self.id = id; self.uuid = uuid; self.kind = kind }
}

public struct WorkspaceSpaceDisplay: Codable, Equatable, Sendable {
    public let id: String
    public let active: UInt64?
    public let orderedSpaces: [WorkspaceSpace]
    public init(id: String, active: UInt64?, orderedSpaces: [WorkspaceSpace]) {
        self.id = id; self.active = active; self.orderedSpaces = orderedSpaces
    }
}

public struct WorkspaceWindow: Codable, Equatable, Sendable {
    public var systemID: UInt32?
    public var identifier: String?
    public var title: String
    public var document: String?
    public var frame: CGRect
    public var displayID: String?
    public var spaces: [UInt64] = []
    public var minimized = false
    public var fullscreen = false
    public var focused = false
    // nil is the legacy format and denotes an Accessibility-backed record.
    public var desktopMetadataOnly: Bool?
    public var ordinal: Int

    public init(systemID: UInt32? = nil, identifier: String? = nil, title: String = "",
                document: String? = nil, frame: CGRect, displayID: String? = nil, ordinal: Int) {
        self.systemID = systemID; self.identifier = identifier; self.title = title
        self.document = document; self.frame = frame; self.displayID = displayID; self.ordinal = ordinal
    }
}

public struct WorkspaceBrowserWindow: Codable, Equatable, Sendable {
    public var id: Int
    public var window: WorkspaceWindow
    public var urls: [String]
    public var activeURL: String?
    public init(id: Int, window: WorkspaceWindow, urls: [String], activeURL: String?) {
        self.id = id; self.window = window; self.urls = urls; self.activeURL = activeURL
    }
}

public struct WorkspaceApplication: Codable, Equatable, Sendable {
    public var bundleID: String
    public var launchDate: Date?
    public var windows: [WorkspaceWindow]
    public var browser: [WorkspaceBrowserWindow]?
    public init(bundleID: String, launchDate: Date? = nil, windows: [WorkspaceWindow] = [], browser: [WorkspaceBrowserWindow]? = nil) {
        self.bundleID = bundleID; self.launchDate = launchDate; self.windows = windows; self.browser = browser
    }
}

public struct WorkspaceSnapshot: Codable, Equatable, Sendable, Identifiable {
    public var schema = 1
    public var id = UUID()
    public var capturedAt = Date()
    public var boot: String?
    public var displays: [WorkspaceDisplay]
    public var spaces: [WorkspaceSpaceDisplay]
    public var frontmost: String?
    public var apps: [WorkspaceApplication]
    public init(boot: String?, displays: [WorkspaceDisplay], spaces: [WorkspaceSpaceDisplay],
                frontmost: String?, apps: [WorkspaceApplication]) {
        self.boot = boot; self.displays = displays; self.spaces = spaces; self.frontmost = frontmost; self.apps = apps
    }
    public func hasSameLayout(as other: Self) -> Bool {
        boot == other.boot && frontmost == other.frontmost && displays == other.displays
            && spaces == other.spaces && apps == other.apps
    }
}

public enum WorkspacePolicy {
    public static let captureIntervals = [3_600, 10_800, 21_600]
    public static let defaultCaptureInterval = 21_600

    public static func captureInterval(_ savedValue: Int) -> Int {
        captureIntervals.contains(savedValue) ? savedValue : defaultCaptureInterval
    }

    public static func validFrame(_ frame: CGRect) -> Bool {
        [frame.origin.x, frame.origin.y, frame.width, frame.height].allSatisfy { $0.isFinite && abs($0) < 100_000 }
            && frame.width >= 1 && frame.height >= 1
    }

    public static func approximatelySameFrame(_ frame: CGRect, _ other: CGRect, tolerance: CGFloat = 8) -> Bool {
        abs(frame.minX - other.minX) < tolerance && abs(frame.minY - other.minY) < tolerance
            && abs(frame.width - other.width) < tolerance && abs(frame.height - other.height) < tolerance
    }

    // WindowServer reports desktop coordinates in whole points for some apps.
    // Keep this separate from the looser, cross-launch identity heuristic.
    public static func matchesRestoredFrame(_ actual: CGRect, _ expected: CGRect) -> Bool {
        validFrame(actual) && validFrame(expected) && approximatelySameFrame(actual, expected, tolerance: 1.001)
    }

    public static func destinationFrame(
        for window: WorkspaceWindow, previous: [WorkspaceDisplay], current: [WorkspaceDisplay]
    ) -> CGRect {
        guard let destination = current.first(where: { $0.id == window.displayID }) ?? current.first else { return window.frame }
        let usable = destination.usableFrame
        guard validFrame(usable) else { return window.frame }
        let old = previous.first { $0.id == window.displayID }
        if destination.id == old?.id, usable == old?.usableFrame { return window.frame }
        let original = old?.usableFrame ?? usable
        let scaleX = usable.width / max(1, original.width), scaleY = usable.height / max(1, original.height)
        let width = min(usable.width, max(1, window.frame.width * scaleX))
        let height = min(usable.height, max(1, window.frame.height * scaleY))
        let x = usable.minX + (window.frame.minX - original.minX) * scaleX
        let y = usable.minY + (window.frame.minY - original.minY) * scaleY
        return CGRect(x: max(usable.minX, min(x, usable.maxX - width)),
                      y: max(usable.minY, min(y, usable.maxY - height)), width: width, height: height)
    }

    // IDs are valid only for the same process lifetime. A document or AX
    // identifier outranks titles; geometry, membership and ordinal break ties.
    public static func windowMatches(
        _ saved: [WorkspaceWindow], _ live: [WorkspaceWindow], sameProcess: Bool,
        destinations: [Int: UInt64] = [:]
    ) -> [Int: Int] {
        var result: [Int: Int] = [:]
        var unused = Set(live.indices)
        func pass(_ candidates: (WorkspaceWindow, WorkspaceWindow) -> Bool) {
            for i in saved.indices where result[i] == nil {
                if let j = unused.sorted().filter({ candidates(saved[i], live[$0]) }).min(by: {
                    distance(saved[i], live[$0]) < distance(saved[i], live[$1])
                }) {
                    result[i] = j
                    unused.remove(j)
                }
            }
        }
        if sameProcess { pass { $0.systemID != nil && $0.systemID == $1.systemID } }
        pass { $0.document != nil && $0.document == $1.document }
        pass { $0.identifier != nil && $0.identifier == $1.identifier }
        pass { !$0.title.isEmpty && $0.title == $1.title && ($0.document == nil || $1.document == nil) }
        // Anonymous windows can be uniquely matched by their frame. First
        // use a mapped Desktop to distinguish identical layouts on different
        // Desktops. Never guess between two windows in the same slot.
        func uniqueFramePass(requireDesktop: Bool) {
            let remaining = saved.indices.filter { result[$0] == nil }
            func fits(_ i: Int, _ j: Int) -> Bool {
                let before = saved[i], now = live[j]
                guard (before.desktopMetadataOnly == true || now.desktopMetadataOnly == true)
                    && before.displayID != nil && before.displayID == now.displayID
                    && !before.fullscreen && !now.fullscreen
                    && approximatelySameFrame(before.frame, now.frame) else { return false }
                if requireDesktop {
                    guard let target = destinations[i] else { return false }
                    return now.spaces == [target]
                }
                return true
            }
            let available = unused.sorted()
            for i in remaining {
                let possibilities = available.filter { fits(i, $0) }
                if possibilities.count == 1, let j = possibilities.first,
                   remaining.filter({ fits($0, j) }).count == 1 {
                    result[i] = j
                    unused.remove(j)
                }
            }
        }
        uniqueFramePass(requireDesktop: true)
        uniqueFramePass(requireDesktop: false)
        // A single default window may be repurposed for a single non-document
        // slot (e.g. Electron reopened its main window with a changed title).
        // Never assign multiple unrelated windows based on order alone.
        if saved.count == 1, live.count == 1, result.isEmpty,
           saved[0].desktopMetadataOnly != true, live[0].desktopMetadataOnly != true,
           saved[0].document == nil || saved[0].document == live[0].document {
            result[0] = 0
        }
        return result
    }

    private static func distance(_ a: WorkspaceWindow, _ b: WorkspaceWindow) -> Double {
        abs(a.frame.minX - b.frame.minX) + abs(a.frame.minY - b.frame.minY)
            + abs(a.frame.width - b.frame.width) + abs(a.frame.height - b.frame.height)
            + Double(abs(a.ordinal - b.ordinal)) * 0.01
    }

    public static func desktopDestination(
        for window: WorkspaceWindow, saved: [WorkspaceSpaceDisplay],
        current: [WorkspaceSpaceDisplay], sameBoot: Bool
    ) -> UInt64? {
        guard window.spaces.count == 1, let oldID = window.spaces.first,
              let oldDisplay = saved.first(where: { $0.orderedSpaces.contains { $0.id == oldID } }),
              let liveDisplay = current.first(where: { $0.id == oldDisplay.id }) else { return nil }
        let previous = oldDisplay.orderedSpaces.filter { $0.kind == 0 }
        let live = liveDisplay.orderedSpaces.filter { $0.kind == 0 }
        guard let index = previous.firstIndex(where: { $0.id == oldID }) else { return nil }
        if let uuid = previous[index].uuid, !uuid.isEmpty,
           let exact = live.first(where: { $0.uuid == uuid }) { return exact.id }
        if sameBoot { return live.first { $0.id == oldID }?.id }
        // A missing Desktop is not permission to move to a different ordinal.
        return previous.count == live.count ? live[index].id : nil
    }

    // Stage only on the target display's current ordinary Desktop. Never
    // switch Spaces, use a fullscreen Space, or bring the window to another
    // display just to make it writable.
    public static func geometryStagingDesktop(
        for target: UInt64, in topology: [WorkspaceSpaceDisplay]
    ) -> UInt64? {
        guard let display = topology.first(where: { $0.orderedSpaces.contains { $0.id == target && $0.kind == 0 } }),
              let active = display.active, active != target,
              display.orderedSpaces.contains(where: { $0.id == active && $0.kind == 0 }) else { return nil }
        return active
    }

    public static func browserURL(_ raw: String) -> String? {
        guard raw.utf8.count <= 8_192, var parts = URLComponents(string: raw),
              let scheme = parts.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil else { return nil }
        parts.fragment = nil
        let blocked = ["token", "secret", "password", "session", "auth", "credential", "code", "signature", "key"]
        if let items = parts.queryItems {
            let kept = items.filter { item in !blocked.contains { item.name.lowercased().contains($0) } }
            parts.queryItems = kept.isEmpty ? nil : kept
        }
        return parts.string
    }

    public static func missingBrowserURLs(_ saved: [String], existing: Set<String>) -> [String] {
        var seen = existing
        return saved.compactMap(browserURL).filter { seen.insert($0).inserted }
    }
}
