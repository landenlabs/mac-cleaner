// Copyright (c) 2026 LanDen Labs - Dennis Lang
import Foundation

/// How a folder rule lists its items.
public enum EntryMode: Sendable {
    /// Each file or folder directly under a root is one entry (good for $TMPDIR).
    case children
    /// Each root folder is one entry (good for browser caches with one folder per profile).
    case wholeRoot
}

/// Cleans files in one or more folders, matched by `PathPattern`.
public struct FolderRule: Sendable {
    public var id: String
    public var name: String
    public var category: String
    public var description: String
    public var roots: [String]
    public var pattern = "*"
    public var mode = EntryMode.children
    /// Overrides the minimum file age setting. Use 0 for caches.
    public var minAge: TimeInterval?
    /// Names directly under a root that are never listed.
    public var exclude: [String] = []
    public var risk = RiskLevel.safe
    public var defaultChecked = false
    public var needsFullDisk = false
    /// Bundle ids of apps to quit first.
    public var apps: [String] = []

    func scan(_ ctx: CleanerContext) throws -> CleanupGroup {
        let blocked = needsFullDisk && !ctx.hasFullDiskAccess
        var group = CleanupGroup(id: id, name: name, category: category, description: description, risk: risk, defaultChecked: defaultChecked,
                                 available: !blocked, notice: blocked ? "Needs Full Disk Access" : nil)
        // Without the permission, reading would fail or make macOS ask the user about each app.
        if blocked { return group }

        let cutoff = ctx.cutoff(minAge)
        var seen = Set<String>()
        for root in roots.flatMap(ctx.expand) where seen.insert(root).inserted {
            guard let folder = FileItem(root) else { continue }
            let items = mode == .wholeRoot ? [folder] : (FileWalker.children(root) ?? []).filter { !FileWalker.matches($0.name, exclude) }
            for item in items where mode == .wholeRoot || isOffered(item) {
                var tally = FileWalker.Tally()
                try FileWalker.measure(item, pattern: pattern, cutoff: cutoff, into: &tally)
                // Also offer old folders that hold nothing but empty folders.
                let isEmpty = tally.files == 0 && !tally.skipped && item.kind == .folder && mode == .children && item.newest <= cutoff
                if tally.files == 0 && !isEmpty { continue }
                let user = ctx.openFiles.user(of: item.path)
                group.entries.append(CleanupEntry(
                    key: item.path, detail: user.map { "In use by \($0), will be skipped" } ?? (isEmpty ? "Empty folder" : ""),
                    bytes: tally.bytes, files: tally.files))
            }
        }
        return group
    }

    /// Shared temp folders also hold other users' files.
    private func isOffered(_ item: FileItem) -> Bool { item.kind != .other && item.owner == getuid() }

    func clean(_ entry: CleanupEntry, _ ctx: CleanerContext, _ result: inout CleanResult) {
        guard let item = FileItem(entry.key) else { return }
        if let user = ctx.openFiles.user(of: item.path) {
            result.fail("\(item.path): in use by \(user); skipped")
            return
        }
        if mode == .wholeRoot {
            FileWalker.deleteTree(item, pattern: pattern, cutoff: ctx.cutoff(minAge), removeSelf: false, &result)
        } else if isOffered(item) {
            FileWalker.delete(item, pattern: pattern, cutoff: ctx.cutoff(minAge), &result)
        }
    }
}

public struct TempFilesModule: CleanerModule {
    private let rules: [FolderRule]

    public init(rules: [FolderRule] = TempRuleCatalog.all) { self.rules = rules }

    public let id = "tempfiles"
    public let title = "Temporary Files"
    public let symbol = "clock.arrow.circlepath"
    public let description = "Temporary files, caches, logs and crash reports from macOS, browsers and apps."
    public var fullDiskNote: String? { rules.filter(\.needsFullDisk).map(\.name).joined(separator: ", ") }

    public func cleanWarning(_ groups: [CleanupGroup]) -> String? {
        let selected = rules.filter { rule in groups.contains { $0.id == rule.id && !$0.included.isEmpty } }
        let running = RunningApps.find(selected.flatMap(\.apps))
        return running.isEmpty ? nil : "Quit these apps first, or the caches they use are skipped: \(running.joined(separator: ", "))."
    }

    public func scan(_ context: CleanerContext, progress: Progress) throws -> [CleanupGroup] {
        try rules.map { rule in
            progress("Scanning \(rule.name)...")
            return try rule.scan(context)
        }
    }

    public func clean(_ groups: [CleanupGroup], _ context: CleanerContext, progress: Progress) -> [String: CleanResult] {
        cleanEntries(groups, progress: progress) { group, entry, result in
            rules.first { $0.id == group.id }?.clean(entry, context, &result)
        }
    }
}
