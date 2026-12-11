import Foundation

public struct WorkspaceProfile: Codable, Identifiable {
    public var id = UUID()
    public var name: String
    public var snapshot: WorkspaceSnapshot
    public init(name: String, snapshot: WorkspaceSnapshot) { self.name = name; self.snapshot = snapshot }
}

public struct WorkspaceArchive {
    public static let sizeLimit = 8 * 1024 * 1024
    public let directory: URL
    public init(directory: URL) { self.directory = directory }

    private var history: URL { directory.appendingPathComponent("History", isDirectory: true) }
    private var profilesFile: URL { directory.appendingPathComponent("Profiles.json") }

    public enum Failure: LocalizedError {
        case invalid
        public var errorDescription: String? { "The workspace file is empty, invalid, too large, or from an unsupported version." }
    }

    public func recent() throws -> [WorkspaceSnapshot] {
        try prepare()
        let files = try historyFiles()
        return files.prefix(100).compactMap { url in
            guard let snapshot = try? read(WorkspaceSnapshot.self, from: url), Self.isValid(snapshot) else { return nil }
            return snapshot
        }
    }

    public func save(_ snapshot: WorkspaceSnapshot, retention: Int) throws {
        guard Self.isValid(snapshot) else { throw Failure.invalid }
        try prepare()
        let millis = Int64(snapshot.capturedAt.timeIntervalSince1970 * 1_000)
        let filename = "\(millis)-\(snapshot.id.uuidString).json"
        try write(snapshot, to: history.appendingPathComponent(filename))
        // Only prune after the new snapshot is durable; never remove the one
        // just saved even if the wall clock moved backwards.
        let candidates = try historyFiles().filter { $0.lastPathComponent != filename }
        for url in candidates.dropFirst(max(1, min(50, retention)) - 1) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    public func profiles() throws -> [WorkspaceProfile] {
        guard FileManager.default.fileExists(atPath: profilesFile.path) else { return [] }
        return try read([WorkspaceProfile].self, from: profilesFile)
    }

    public func saveProfiles(_ profiles: [WorkspaceProfile]) throws {
        try prepare()
        try write(profiles, to: profilesFile)
    }

    public func importProfile(from url: URL) throws -> WorkspaceProfile {
        let original = try read(WorkspaceProfile.self, from: url)
        guard Self.isValid(original.snapshot), !original.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Failure.invalid }
        return WorkspaceProfile(name: String(original.name.prefix(80)), snapshot: original.snapshot)
    }

    public func export(_ profile: WorkspaceProfile, to url: URL) throws { try write(profile, to: url) }

    private func historyFiles() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: history, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    private func prepare() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.createDirectory(at: history, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    private func read<T: Decodable>(_ type: T.Type, from url: URL) throws -> T {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let bytes = try handle.read(upToCount: Self.sizeLimit + 1) ?? Data()
        guard bytes.count <= Self.sizeLimit else { throw Failure.invalid }
        return try JSONDecoder().decode(type, from: bytes)
    }

    private func write<T: Encodable>(_ value: T, to url: URL) throws {
        let data = try JSONEncoder().encode(value)
        guard data.count <= Self.sizeLimit else { throw Failure.invalid }
        try data.write(to: url, options: .atomic)
    }

    private static func isValid(_ snapshot: WorkspaceSnapshot) -> Bool {
        snapshot.schema == 1 && (0..<40_000_000_000).contains(snapshot.capturedAt.timeIntervalSince1970)
            && !snapshot.apps.isEmpty && snapshot.apps.count <= 128
            && snapshot.displays.allSatisfy { WorkspacePolicy.validFrame($0.usableFrame) }
            && snapshot.apps.allSatisfy { app in
                !app.bundleID.isEmpty && app.bundleID.utf8.count <= 255
                    && app.windows.count <= 256 && app.windows.allSatisfy { WorkspacePolicy.validFrame($0.frame) }
                    && (app.browser ?? []).allSatisfy { WorkspacePolicy.validFrame($0.window.frame) }
            }
    }
}
