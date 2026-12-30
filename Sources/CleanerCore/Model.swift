// Copyright (c) 2026 LanDen Labs - Dennis Lang
import Foundation

/// How risky it is to clean a group. Drives UI hints and the confirmation text.
public enum RiskLevel: Int, Comparable, Sendable {
    case safe, low, medium, high
    public static func < (a: RiskLevel, b: RiskLevel) -> Bool { a.rawValue < b.rawValue }
}

/// One removable item inside a group: a file, a folder, or a few paths that belong together.
public struct CleanupEntry: Identifiable, Sendable {
    /// Stable identifier. Used to remember exclusions and how often this item was cleaned.
    public var key: String
    public var display: String
    /// Extra info, such as the reason an item is flagged.
    public var detail: String
    public var bytes: Int64
    public var files: Int
    /// The files or folders to clean. For information-only entries: what "Show in Finder" opens.
    public var paths: [String]
    /// false when the user unchecked this item.
    public var included = true

    public var id: String { key }

    public init(key: String, display: String? = nil, detail: String = "", bytes: Int64 = 0, files: Int = 0, paths: [String]? = nil) {
        self.key = key
        self.display = display ?? key
        self.detail = detail
        self.bytes = bytes
        self.files = files
        self.paths = paths ?? [key]
    }
}

/// A category of cleanable items that the user enables or disables with one checkbox.
public struct CleanupGroup: Identifiable, Sendable {
    public var id: String
    public var name: String
    public var category: String
    public var description: String
    public var risk: RiskLevel
    /// Selection used when the user has no remembered choice for this group.
    public var defaultChecked: Bool
    /// true for lists that only inform and can't be cleaned.
    public var infoOnly: Bool
    /// false when the group can't be cleaned right now.
    public var available: Bool
    /// Short status shown next to the group, e.g. "Needs Full Disk Access".
    public var notice: String?
    public var entries: [CleanupEntry] = []

    public init(id: String, name: String, category: String, description: String, risk: RiskLevel = .safe,
                defaultChecked: Bool = false, infoOnly: Bool = false, available: Bool = true, notice: String? = nil) {
        self.id = id
        self.name = name
        self.category = category
        self.description = description
        self.risk = risk
        self.defaultChecked = defaultChecked
        self.infoOnly = infoOnly
        self.available = available && !infoOnly
        self.notice = infoOnly ? (notice ?? "Information only") : notice
    }

    public var included: [CleanupEntry] { entries.filter(\.included) }
    public var totalBytes: Int64 { entries.reduce(0) { $0 + $1.bytes } }
    public var totalFiles: Int { entries.reduce(0) { $0 + $1.files } }
    public var includedBytes: Int64 { entries.reduce(0) { $0 + ($1.included ? $1.bytes : 0) } }
    public var includedFiles: Int { entries.reduce(0) { $0 + ($1.included ? $1.files : 0) } }
}

public struct CleanResult: Sendable {
    public var bytesFreed: Int64 = 0
    public var itemsRemoved = 0
    public var itemsFailed = 0
    /// Keys of the entries that were cleaned, fully or in part. Used for history.
    public var cleanedKeys: [String] = []
    public private(set) var errors: [String] = []

    private static let maxErrors = 200

    public init() {}

    public mutating func fail(_ message: String) {
        itemsFailed += 1
        if errors.count < Self.maxErrors { errors.append(message) }
    }

    public mutating func add(_ other: CleanResult) {
        bytesFreed += other.bytesFreed
        itemsRemoved += other.itemsRemoved
        itemsFailed += other.itemsFailed
        cleanedKeys += other.cleanedKeys
        errors += other.errors.prefix(max(0, Self.maxErrors - errors.count))
    }
}

/// Settings and facts for one scan or one cleaning. Make a new one each time, so open files are read again.
public struct CleanerContext: Sendable {
    /// Temp files newer than this are kept because they may still be needed.
    public var minFileAge: TimeInterval
    public var hasFullDiskAccess: Bool
    /// Also return information-only groups that list every item, not only problems.
    public var showAll: Bool
    /// Folders to search for build output, from Settings. May start with "~".
    public var projectFolders: [String]
    /// Tests use another home folder.
    public var home: String
    public var tempDirectory: String
    public var backupDirectory: String
    public let openFiles: OpenFiles

    public init(minFileAge: TimeInterval = 24 * 3600, hasFullDiskAccess: Bool = false, showAll: Bool = false, projectFolders: [String] = [],
                home: String = NSHomeDirectory(), tempDirectory: String = NSTemporaryDirectory(),
                backupDirectory: String = SystemInfo.backupDirectory, openFiles: OpenFiles = OpenFiles()) {
        self.minFileAge = minFileAge
        self.hasFullDiskAccess = hasFullDiskAccess
        self.showAll = showAll
        self.projectFolders = projectFolders
        self.home = home
        self.tempDirectory = tempDirectory
        self.backupDirectory = backupDirectory
        self.openFiles = openFiles
    }

    /// Items changed after this are kept. An age of zero means any age.
    public func cutoff(_ age: TimeInterval? = nil) -> Date {
        let age = age ?? minFileAge
        return age <= 0 ? .distantFuture : Date().addingTimeInterval(-age)
    }

    public func expand(_ pattern: String) -> [String] { PathPattern.expand(pattern, home: home, temp: tempDirectory) }
}

public typealias Progress = @Sendable (String) -> Void

/// A cleanup area: temp files, build output, startup items, and so on.
/// `scan` and `clean` block, so call them from a background task. Both stop when that task is cancelled.
public protocol CleanerModule: Sendable {
    var id: String { get }
    var title: String { get }
    var symbol: String { get }
    var description: String { get }
    /// false for modules where size on disk means nothing.
    var reportsSize: Bool { get }
    /// true when the module can list every item, not only the ones to clean.
    var supportsShowAll: Bool { get }
    /// true when the module only lists things. Its page goes under "Status".
    var reportOnly: Bool { get }
    /// What in this module needs Full Disk Access, or nil when nothing does.
    var fullDiskNote: String? { get }
    /// What happens to cleaned items, for the confirmation dialog.
    var disposal: String { get }

    /// Something to warn about before cleaning these groups, such as an app to quit first.
    func cleanWarning(_ groups: [CleanupGroup]) -> String?
    func scan(_ context: CleanerContext, progress: Progress) throws -> [CleanupGroup]
    /// Cleans the included entries. When cancelled, returns what was done so far.
    func clean(_ groups: [CleanupGroup], _ context: CleanerContext, progress: Progress) -> [String: CleanResult]
}

public extension CleanerModule {
    var reportsSize: Bool { true }
    var supportsShowAll: Bool { false }
    var reportOnly: Bool { false }
    var fullDiskNote: String? { nil }
    var disposal: String { "Deleted files do not go to the Trash." }
    func cleanWarning(_ groups: [CleanupGroup]) -> String? { nil }

    /// Runs `body` for each included entry, and records the entry as cleaned when something was removed.
    func cleanEntries(_ groups: [CleanupGroup], progress: Progress,
                      _ body: (CleanupGroup, CleanupEntry, inout CleanResult) -> Void) -> [String: CleanResult] {
        var results = [String: CleanResult]()
        for group in groups where group.available && !group.infoOnly {
            var result = CleanResult()
            for entry in group.included {
                if Task.isCancelled { break }
                progress("Cleaning \(entry.display)...")
                let before = result.itemsRemoved
                body(group, entry, &result)
                if result.itemsRemoved > before { result.cleanedKeys.append(entry.key) }
            }
            results[group.id] = result
        }
        return results
    }
}

public enum ModuleCatalog {
    /// One page per module. Add new modules here.
    public static func all() -> [CleanerModule] {
        [TempFilesModule(), ChromeModule(), AppLeftoversModule(), StartupModule(), IdeVersionsModule(), BuildOutputModule(), StorageModule()]
    }
}
