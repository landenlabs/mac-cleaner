// Copyright (c) 2026 LanDen Labs - Dennis Lang
import Foundation

public struct EntryHistory: Codable, Sendable {
    public var timesCleaned = 0
    public var lastCleaned = Date.distantPast

    public init() {}
}

/// What the app remembers about one cleanup group.
public struct GroupHistory: Codable, Sendable {
    public var timesCleaned = 0
    public var lastCleaned: Date?
    public var totalBytesCleaned: Int64 = 0
    /// The user's last checkbox choice; nil means "use the group default".
    public var checked: Bool?
    public var entries = [String: EntryHistory]()

    public init() {}
}

public struct CleanupLogRecord: Codable, Sendable {
    public var when: Date
    public var module: String
    public var groups: Int
    public var bytesFreed: Int64
    public var itemsRemoved: Int
    public var itemsFailed: Int

    public init(when: Date = Date(), module: String, groups: Int, result: CleanResult) {
        self.when = when
        self.module = module
        self.groups = groups
        bytesFreed = result.bytesFreed
        itemsRemoved = result.itemsRemoved
        itemsFailed = result.itemsFailed
    }
}

/// Saved settings and cleanup history, stored as JSON.
public struct AppState: Codable, Sendable {
    private static let maxEntriesPerGroup = 500
    private static let maxLog = 100

    public var minFileAgeHours = 24
    /// "system", "light" or "dark".
    public var theme = "system"
    public var projectFolders = [String]()
    public var showAllModules = Set<String>()
    public var groups = [String: GroupHistory]()
    public var excluded = Set<String>()
    public var log = [CleanupLogRecord]()

    public init() {}

    /// Missing values keep their defaults, so files from older versions still load.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        minFileAgeHours = try c.decodeIfPresent(Int.self, forKey: .minFileAgeHours) ?? 24
        theme = try c.decodeIfPresent(String.self, forKey: .theme) ?? "system"
        projectFolders = try c.decodeIfPresent([String].self, forKey: .projectFolders) ?? []
        showAllModules = try c.decodeIfPresent(Set<String>.self, forKey: .showAllModules) ?? []
        groups = try c.decodeIfPresent([String: GroupHistory].self, forKey: .groups) ?? [:]
        excluded = try c.decodeIfPresent(Set<String>.self, forKey: .excluded) ?? []
        log = try c.decodeIfPresent([CleanupLogRecord].self, forKey: .log) ?? []
    }

    /// The remembered choice, else checked if it was cleaned before, else the default.
    public func resolveChecked(_ group: CleanupGroup) -> Bool {
        guard let history = groups[group.id] else { return group.defaultChecked }
        return history.checked ?? (history.timesCleaned > 0 || group.defaultChecked)
    }

    public mutating func record(_ groupId: String, _ result: CleanResult) {
        var history = groups[groupId] ?? GroupHistory()
        history.timesCleaned += 1
        history.lastCleaned = Date()
        history.totalBytesCleaned += result.bytesFreed
        for key in Set(result.cleanedKeys) {
            history.entries[key, default: EntryHistory()].timesCleaned += 1
            history.entries[key]?.lastCleaned = Date()
        }
        // Keep the file small: drop the least-used entries.
        if history.entries.count > Self.maxEntriesPerGroup {
            let keep = history.entries.sorted { ($0.value.timesCleaned, $0.value.lastCleaned) > ($1.value.timesCleaned, $1.value.lastCleaned) }
            history.entries = Dictionary(uniqueKeysWithValues: keep.prefix(Self.maxEntriesPerGroup).map { ($0.key, $0.value) })
        }
        groups[groupId] = history
    }

    public mutating func addLog(_ record: CleanupLogRecord) {
        log.append(record)
        log.removeFirst(max(0, log.count - Self.maxLog))
    }

    public static var defaultPath: String { SystemInfo.dataDirectory + "/state.json" }

    public static func load(_ path: String = defaultPath) -> AppState {
        guard let data = FileManager.default.contents(atPath: path) else { return AppState() }
        if let state = try? JSONDecoder().decode(AppState.self, from: data) { return state }
        // A broken state file should never stop the app. Keep a copy and start fresh.
        try? data.write(to: URL(fileURLWithPath: path + ".bad"))
        return AppState()
    }

    public func save(_ path: String = defaultPath) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try encoder.encode(self).write(to: URL(fileURLWithPath: path), options: .atomic)
    }
}
