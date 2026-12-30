// Copyright (c) 2026 LanDen Labs - Dennis Lang
import Foundation

/// Finds the cache folders that Android Studio and JetBrains IDEs leave in ~/Library/Caches after an upgrade.
/// Each version has its own folder. The newest one of each product, and any version that is still installed,
/// is never offered. Settings, plugins and scratch files (in ~/Library/Application Support) are not touched.
public struct IdeVersionsModule: CleanerModule {
    private static let localHistory = "LocalHistory"
    private static let historyGroup = "ide.old.history"

    private struct OldVersion {
        let folder: FileItem
        let reason: String
    }

    public init() {}

    public let id = "ideversions"
    public let title = "Old IDE Versions"
    public let symbol = "square.stack.3d.up"
    public let description = "Caches left behind by earlier versions of Android Studio and JetBrains IDEs."

    public func cleanWarning(_ groups: [CleanupGroup]) -> String? {
        let running = RunningApps.find(RunningApps.ides)
        return running.isEmpty ? nil : "\(running.joined(separator: ", ")) is running. Quit it first for the best result."
    }

    public func scan(_ context: CleanerContext, progress: Progress) throws -> [CleanupGroup] {
        var caches = CleanupGroup(id: "ide.old.caches", name: "Caches of old IDE versions", category: "IDE",
                                  description: "Indexes and caches of versions you have upgraded from. The newest version and installed versions are kept, "
                                      + "and so are settings and plugins. If you reinstall an old version, it builds these again.", risk: .low)
        var history = CleanupGroup(id: Self.historyGroup, name: "Local History of old IDE versions", category: "IDE",
                                   description: "Earlier copies of files you edited (Local History). This can't be rebuilt. "
                                       + "Clean it only if you don't need to recover old edits.", risk: .medium)
        for old in Self.findOldVersions(context) {
            progress("Measuring \(old.folder.name)...")
            for isHistory in [false, true] {
                var tally = FileWalker.Tally()
                for item in Self.contents(old.folder.path, history: isHistory) { try FileWalker.measure(item, into: &tally) }
                guard tally.files > 0 else { continue }
                let path = isHistory ? old.folder.path + "/" + Self.localHistory : old.folder.path
                let entry = CleanupEntry(key: path, detail: "\(old.reason)   Last used: \(old.folder.modified.formatted(date: .numeric, time: .omitted))",
                                         bytes: tally.bytes, files: tally.files, paths: [old.folder.path])
                if isHistory { history.entries.append(entry) } else { caches.entries.append(entry) }
            }
        }
        return [caches, history]
    }

    public func clean(_ groups: [CleanupGroup], _ context: CleanerContext, progress: Progress) -> [String: CleanResult] {
        // Check again: an IDE may have been installed since the scan. Done once, before .home files are deleted.
        let stillOld = Set(Self.findOldVersions(context).map(\.folder.path))
        return cleanEntries(groups, progress: progress) { group, entry, result in
            let folder = entry.paths[0]
            guard stillOld.contains(folder) else {
                result.fail("\(folder): now in use or gone; skipped. Scan again.")
                return
            }
            if let user = context.openFiles.user(of: folder) {
                result.fail("\(folder): in use by \(user); skipped")
                return
            }
            for item in Self.contents(folder, history: group.id == Self.historyGroup) { FileWalker.delete(item, &result) }
            rmdir(folder) // fails, harmlessly, when something is left
        }
    }

    /// The items in a version's folder: only Local History, or everything else.
    private static func contents(_ folder: String, history: Bool) -> [FileItem] {
        (FileWalker.children(folder) ?? []).filter { ($0.name.lowercased() == localHistory.lowercased()) == history }
    }

    private static func findOldVersions(_ context: CleanerContext) -> [OldVersion] {
        var old = [OldVersion]()
        for root in ["~/Library/Caches/Google", "~/Library/Caches/JetBrains"].flatMap(context.expand) {
            var products = [String: [(folder: FileItem, version: String)]]()
            for folder in FileWalker.folders(root) {
                // A product name and a version that starts with a year, such as AndroidStudio2025.2.3.
                guard let match = folder.name.wholeMatch(of: #/([A-Za-z][A-Za-z\-]*)(20\d\d\.\d+(?:\.\d+)?)/#) else { continue }
                products[match.1.lowercased(), default: []].append((folder, String(match.2)))
            }
            for versions in products.values {
                let sorted = versions.sorted { $0.version.compare($1.version, options: .numeric) == .orderedDescending }
                for (folder, _) in sorted.dropFirst() {
                    if let reason = supersededReason(folder, newest: sorted[0].folder.name) { old.append(OldVersion(folder: folder, reason: reason)) }
                }
            }
        }
        return old.sorted { $0.folder.path < $1.folder.path }
    }

    /// Says why a version's data is no longer needed, or returns nil when that version is, or may be, installed.
    /// The .home file holds the program folder, and product-info.json there names the data folder it uses now.
    private static func supersededReason(_ folder: FileItem, newest: String) -> String? {
        let homeFile = folder.path + "/.home"
        guard FileWalker.exists(homeFile) else { return "Newer version found: \(newest). Install folder not recorded." }
        guard let home = (try? String(contentsOfFile: homeFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        if SystemInfo.isProvablyMissing(home) { return "No longer installed in \(home)" }
        guard let data = ["/Resources/product-info.json", "/product-info.json"].lazy.compactMap({ FileManager.default.contents(atPath: home + $0) }).first,
              let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let current = info["dataDirectoryName"] as? String, !current.isEmpty else { return nil }
        return current.lowercased() == folder.name.lowercased() ? nil : "Upgraded to \(current)"
    }
}
