// Copyright (c) 2026 LanDen Labs - Dennis Lang
import AppKit
import Foundation

/// Finds data in ~/Library of apps that are no longer installed. Only items named after a bundle id
/// (com.vendor.app) are looked at, and only when nothing from that vendor is installed, running or started by launchd.
/// Command-line tools can't be recognized, so nothing is checked by default and items go to the Trash.
public struct AppLeftoversModule: CleanerModule {
    private static let minAge: TimeInterval = 30 * 24 * 3600

    private struct Place {
        let id, name, folder: String
        let suffix: String
    }

    private static let places = [
        Place(id: "leftover.support", name: "Application data", folder: "Application Support", suffix: ""),
        Place(id: "leftover.caches", name: "Caches", folder: "Caches", suffix: ""),
        Place(id: "leftover.web", name: "Web data", folder: "HTTPStorages", suffix: ""),
        Place(id: "leftover.web", name: "Web data", folder: "HTTPStorages", suffix: ".binarycookies"),
        Place(id: "leftover.web", name: "Web data", folder: "WebKit", suffix: ""),
        Place(id: "leftover.state", name: "Saved windows", folder: "Saved Application State", suffix: ".savedState"),
        Place(id: "leftover.prefs", name: "Settings", folder: "Preferences", suffix: ".plist"),
    ]

    private let installedIds: @Sendable (Progress) -> Set<String>?

    /// - Parameter installedIds: bundle ids of everything installed, or nil when they can't be listed.
    public init(installedIds: @escaping @Sendable (Progress) -> Set<String>? = AppLeftoversModule.findInstalledIds) { self.installedIds = installedIds }

    public let id = "leftovers"
    public let title = "App Leftovers"
    public let symbol = "app.dashed"
    public let description = "Data of apps that are no longer installed. Review each item: data of command-line tools can look the same."
    public let disposal = "Items are moved to the Trash. Space is freed when you empty it."

    public func scan(_ context: CleanerContext, progress: Progress) throws -> [CleanupGroup] {
        let vendors = installedIds(progress).map { Set($0.compactMap(Self.vendor)) }
        var groups = [CleanupGroup]()
        for place in Self.places {
            try Task.checkCancellation()
            progress("Looking in \(place.folder)...")
            let index = groups.firstIndex { $0.id == place.id } ?? groups.count
            if index == groups.count {
                groups.append(CleanupGroup(id: place.id, name: "\(place.name) of removed apps", category: "Leftovers",
                                           description: "Items named after an app whose vendor has nothing installed on this Mac, unchanged for 30 days.",
                                           risk: .medium, available: vendors != nil, notice: vendors == nil ? "Installed apps couldn't be listed" : nil))
            }
            guard let vendors else { continue }
            for item in FileWalker.children("\(context.home)/Library/\(place.folder)") ?? [] {
                guard let bundleId = Self.bundleId(item, place), let vendor = Self.vendor(bundleId), !vendors.contains(vendor) else { continue }
                var tally = FileWalker.Tally()
                try FileWalker.measure(item, into: &tally)
                guard max(tally.newest, item.newest) <= context.cutoff(Self.minAge) else { continue }
                groups[index].entries.append(CleanupEntry(
                    key: item.path, detail: "No app from \(vendor) found   Last changed: \(max(tally.newest, item.modified).formatted(date: .numeric, time: .omitted))",
                    bytes: tally.bytes, files: tally.files))
            }
        }
        return groups
    }

    public func clean(_ groups: [CleanupGroup], _ context: CleanerContext, progress: Progress) -> [String: CleanResult] {
        // Check again: the app may have been installed since the scan.
        guard let ids = installedIds(progress) else {
            var result = CleanResult()
            result.fail("Installed apps couldn't be listed, so nothing was removed.")
            return groups.first.map { [$0.id: result] } ?? [:]
        }
        let vendors = Set(ids.compactMap(Self.vendor))
        return cleanEntries(groups, progress: progress) { group, entry, result in
            guard let item = FileItem(entry.key) else { return }
            guard let place = Self.places.first(where: { $0.id == group.id && item.path.hasPrefix("\(context.home)/Library/\($0.folder)/") && item.name.hasSuffix($0.suffix) }),
                  let bundleId = Self.bundleId(item, place), let vendor = Self.vendor(bundleId), !vendors.contains(vendor) else {
                result.fail("\(item.path): its app is installed now; skipped")
                return
            }
            if let user = context.openFiles.user(of: item.path) {
                result.fail("\(item.path): in use by \(user); skipped")
                return
            }
            do {
                try FileManager.default.trashItem(at: URL(fileURLWithPath: item.path), resultingItemURL: nil)
                result.itemsRemoved += 1
                result.bytesFreed += entry.bytes
            } catch {
                result.fail("\(item.path): \(error.localizedDescription)")
            }
        }
    }

    /// The bundle id an item is named after, or nil when it isn't, or belongs to macOS.
    private static func bundleId(_ item: FileItem, _ place: Place) -> String? {
        guard item.kind == .file || item.kind == .folder, item.name.hasSuffix(place.suffix) else { return nil }
        if place.suffix.isEmpty, item.name.hasSuffix(".binarycookies") || item.name.hasSuffix(".plist") { return nil }
        let name = String(item.name.dropLast(place.suffix.count))
        guard name.wholeMatch(of: #/(com|org|net|io|co|de|me|app|dev|uk|us|eu|fr|ch|at|nl|se|jp|cn|ru|tv|ai|company)(\.[A-Za-z0-9_\-]+){2,}/#) != nil else { return nil }
        return ["com.apple", "org.cups"].contains(vendor(name)) ? nil : name
    }

    /// "com.vendor" of com.vendor.app. A signing team may come first, as in 2BUA8C4S2C.com.1password.helper.
    static func vendor(_ bundleId: String) -> String? {
        var parts = bundleId.lowercased().split(separator: ".")
        if let first = bundleId.split(separator: ".").first, first.count == 10, first.allSatisfy({ $0.isUppercase || $0.isNumber }) { parts.removeFirst() }
        if parts.first == "group" { parts.removeFirst() }
        return parts.count >= 2 ? parts.prefix(2).joined(separator: ".") : nil
    }

    @Sendable public static func findInstalledIds(_ progress: Progress) -> Set<String>? {
        progress("Listing installed apps...")
        // Spotlight finds apps anywhere. If it is off, an app outside the usual folders would look removed.
        guard let (status, data) = SystemInfo.run("/usr/bin/mdfind", ["kMDItemContentTypeTree == 'com.apple.application-bundle'"]), status == 0 else { return nil }
        var apps = Set(String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init))
        guard apps.contains(where: { $0.hasPrefix("/Applications/") }) else { return nil }
        for folder in ["/Applications", NSHomeDirectory() + "/Applications"] {
            for item in FileWalker.folders(folder) {
                if item.name.hasSuffix(".app") { apps.insert(item.path) }
                else { apps.formUnion(FileWalker.folders(item.path).map(\.path).filter { $0.hasSuffix(".app") }) }
            }
        }
        // An app in the Trash is not installed.
        var ids = Set(apps.filter { !$0.contains("/.Trash/") }.compactMap { app -> String? in
            guard let data = FileManager.default.contents(atPath: app + "/Contents/Info.plist") else { return nil }
            return (try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])?["CFBundleIdentifier"] as? String
        })
        ids.formUnion(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        // Agents, daemons and helpers without an app, such as drivers.
        for folder in [NSHomeDirectory() + "/Library/LaunchAgents", "/Library/LaunchAgents", "/Library/LaunchDaemons", "/Library/PrivilegedHelperTools"] {
            ids.formUnion((FileWalker.children(folder) ?? []).map(\.name))
        }
        // Packages installed by .pkg installers, which may hold only command-line tools.
        if let (_, packages) = SystemInfo.run("/usr/sbin/pkgutil", ["--pkgs"]) {
            ids.formUnion(String(decoding: packages, as: UTF8.self).split(separator: "\n").map(String.init))
        }
        return ids
    }
}
