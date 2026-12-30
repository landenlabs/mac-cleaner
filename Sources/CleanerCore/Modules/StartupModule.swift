// Copyright (c) 2026 LanDen Labs - Dennis Lang
import Foundation

/// Finds launchd agents and daemons whose program is gone. Yours can be removed; those in /Library need
/// administrator rights, so they are only listed.
public struct StartupModule: CleanerModule {
    private struct Job {
        let path, label: String
        /// nil when the file doesn't name a program with a full path.
        let program: String?
    }

    /// Tests use their own folders and don't call launchctl.
    private let systemFolders: [String]
    private let unload: Bool

    public init(systemFolders: [String] = ["/Library/LaunchAgents", "/Library/LaunchDaemons"], unload: Bool = true) {
        self.systemFolders = systemFolders
        self.unload = unload
    }

    public let id = "startup"
    public let title = "Startup Items"
    public let symbol = "power"
    public let description = "Launch agents and daemons whose program no longer exists. Login items that apps add are managed in System Settings > General > Login Items."
    public let reportsSize = false
    public let supportsShowAll = true
    public let disposal = "Removed items are moved to the backup folder."

    public func scan(_ context: CleanerContext, progress: Progress) throws -> [CleanupGroup] {
        progress("Reading launch agents and daemons...")
        let mine = Self.jobs(in: context.home + "/Library/LaunchAgents")
        let system = systemFolders.flatMap(Self.jobs)
        var groups = [
            CleanupGroup(id: "startup.agents", name: "Broken launch agents", category: "Startup",
                         description: "Your launch agents whose program is gone. macOS tries to start them each time you log in.", risk: .low, defaultChecked: true),
            CleanupGroup(id: "startup.system", name: "Broken items for all users", category: "Startup",
                         description: "Items in /Library whose program is gone. Removing them needs administrator rights: delete them in Finder.", infoOnly: true),
        ]
        groups[0].entries = mine.filter(Self.isBroken).map { Self.entry($0, note: "Missing: ") }
        groups[1].entries = system.filter(Self.isBroken).map { Self.entry($0, note: "Missing: ") }
        if context.showAll {
            var all = CleanupGroup(id: "startup.all", name: "All launch agents and daemons", category: "Startup",
                                   description: "Every item in the LaunchAgents and LaunchDaemons folders, except those of macOS.", infoOnly: true)
            all.entries = (mine + system).map { Self.entry($0, note: "") }
            groups.append(all)
        }
        return groups
    }

    public func clean(_ groups: [CleanupGroup], _ context: CleanerContext, progress: Progress) -> [String: CleanResult] {
        cleanEntries(groups, progress: progress) { _, entry, result in
            guard let job = Self.read(entry.key), Self.isBroken(job) else {
                result.fail("\(entry.key): changed since the scan; skipped. Scan again.")
                return
            }
            let stamp = Date().formatted(.verbatim("\(year: .defaultDigits)\(month: .twoDigits)\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)",
                                                   timeZone: .current, calendar: .current))
            let folder = context.backupDirectory + "/LaunchAgents-" + stamp
            do {
                try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
                try FileManager.default.moveItem(atPath: job.path, toPath: folder + "/" + (job.path as NSString).lastPathComponent)
                result.itemsRemoved += 1
            } catch {
                result.fail("\(job.path): \(error.localizedDescription)")
                return
            }
            // It may not be loaded, so the outcome doesn't matter.
            if unload { _ = SystemInfo.run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(job.label)"]) }
        }
    }

    private static func entry(_ job: Job, note: String) -> CleanupEntry {
        CleanupEntry(key: job.path, display: job.label, detail: note + (job.program ?? "(no program path)"), files: 1)
    }

    private static func isBroken(_ job: Job) -> Bool { job.program.map(SystemInfo.isProvablyMissing) ?? false }

    private static func jobs(in folder: String) -> [Job] {
        (FileWalker.children(folder) ?? []).filter { $0.kind == .file && $0.name.hasSuffix(".plist") }.compactMap { read($0.path) }.sorted { $0.label < $1.label }
    }

    private static func read(_ path: String) -> Job? {
        guard let data = FileManager.default.contents(atPath: path),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let label = plist["Label"] as? String else { return nil }
        let program = plist["Program"] as? String ?? (plist["ProgramArguments"] as? [String])?.first
        return Job(path: path, label: label, program: program.flatMap { $0.hasPrefix("/") ? $0 : nil })
    }
}
