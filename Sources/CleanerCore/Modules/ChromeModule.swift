// Copyright (c) 2026 LanDen Labs - Dennis Lang
import Foundation

/// Removes the traces Chrome leaves behind in every profile. Bookmarks, saved passwords, extensions and settings
/// are never listed. Nothing is deleted while Chrome is running: macOS would let us delete a database it is using.
public struct ChromeModule: CleanerModule {
    private struct ProfileRule {
        let id, name, description: String
        let risk: RiskLevel
        var defaultChecked = false
        let items: [String]
    }

    private struct Install {
        let name, folder, bundleId: String
    }

    private static let installs = [
        Install(name: "Chrome", folder: "Google/Chrome", bundleId: "com.google.Chrome"),
        Install(name: "Chrome Beta", folder: "Google/Chrome Beta", bundleId: "com.google.Chrome.beta"),
        Install(name: "Chrome Canary", folder: "Google/Chrome Canary", bundleId: "com.google.Chrome.canary"),
        Install(name: "Chromium", folder: "Chromium", bundleId: "org.chromium.Chromium"),
    ]

    /// A SQLite database and the files that belong to it. The database itself must come first.
    private static let databaseSuffixes = ["", "-journal", "-wal", "-shm"]

    private static let rules = [
        ProfileRule(id: "chrome.cache", name: "Caches", description: "Cached pages, scripts and graphics. Chrome downloads or rebuilds them as needed.",
                    risk: .safe, defaultChecked: true,
                    items: ["Cache", "Code Cache", "GPUCache", "DawnCache", "DawnGraphiteCache", "DawnWebGPUCache", "Shared Dictionary", "Download Service", "Affiliation Database"]),
        ProfileRule(id: "chrome.history", name: "Browsing and download history",
                    description: "Visited pages, the download list, most-visited sites, site icons, address bar suggestions and media history. The downloaded files are kept.",
                    risk: .medium,
                    items: ["History", "Visited Links", "Top Sites", "Shortcuts", "Favicons", "Network Action Predictor", "HistoryEmbeddings", "Media History", "DownloadMetadata"]),
        ProfileRule(id: "chrome.cookies", name: "Cookies", description: "Signs you out of websites in every listed profile.", risk: .high, items: ["Cookies"]),
        ProfileRule(id: "chrome.sessions", name: "Open tabs and sessions",
                    description: "Chrome can't reopen the tabs and windows from your last session after this.", risk: .medium, items: ["Sessions", "Sessions_Encrypted"]),
        ProfileRule(id: "chrome.sitestorage", name: "Site storage",
                    description: "Data that websites and web apps keep in Chrome, including offline data that was never uploaded. Signs you out of web apps.", risk: .high,
                    items: ["Local Storage", "Session Storage", "IndexedDB", "File System", "Service Worker", "blob_storage", "SharedStorage", "Platform Notifications"]),
        ProfileRule(id: "chrome.tracking", name: "Advertising and network records",
                    description: "Ad topics and interest groups, bounce tracking (DIPS), trust tokens, network reports, and the list of sites that asked for HTTPS only.", risk: .low,
                    items: ["Conversions", "InterestGroups", "BrowsingTopicsSiteData", "BrowsingTopicsState", "DIPS", "Trust Tokens", "heavy_ad_intervention_opt_out.db",
                            "Reporting and NEL", "Network Persistent State", "TransportSecurity", "SCT Auditing Pending Reports"]),
    ]

    /// Items that all profiles share.
    private static let sharedItems = ["Crashpad", "GrShaderCache", "ShaderCache", "GraphiteDawnCache", "GPUPersistentCache", "Local Traces", "BrowserMetrics"]

    private let runningApps: @Sendable ([String]) -> [String]

    public init(runningApps: @escaping @Sendable ([String]) -> [String] = { RunningApps.find($0) }) { self.runningApps = runningApps }

    public let id = "chrome"
    public let title = "Chrome Deep Clean"
    public let symbol = "globe"
    public let description = "Traces of browsing in every Chrome profile. Bookmarks, passwords and extensions are kept. Quit Chrome first."

    public func cleanWarning(_ groups: [CleanupGroup]) -> String? {
        let running = runningApps(Self.installs.map(\.bundleId))
        return running.isEmpty ? nil : "\(running.joined(separator: ", ")) is running, so its items will be skipped. Quit it first."
    }

    public func scan(_ context: CleanerContext, progress: Progress) throws -> [CleanupGroup] {
        let support = context.home + "/Library/Application Support/", caches = context.home + "/Library/Caches/"
        var groups = [CleanupGroup]()
        for rule in Self.rules {
            progress("Scanning Chrome: \(rule.name)...")
            var group = CleanupGroup(id: rule.id, name: rule.name, category: "Chrome", description: rule.description, risk: rule.risk, defaultChecked: rule.defaultChecked)
            for install in Self.installs {
                for (folder, label) in profiles(support + install.folder, install.name) {
                    // Chrome 96 and later may keep cookies and network records in a Network folder. Page caches are in ~/Library/Caches.
                    let places = ["\(support)\(install.folder)/\(folder)", "\(support)\(install.folder)/\(folder)/Network", "\(caches)\(install.folder)/\(folder)"]
                    for place in places {
                        for item in rule.items { try add(place + "/" + item, "\(label): \(item)", to: &group) }
                    }
                }
            }
            groups.append(group)
        }
        var shared = CleanupGroup(id: "chrome.shared", name: "Crash reports and shared caches", category: "Chrome",
                                  description: "Crash reports, traces, usage metrics and graphics caches shared by all profiles.", defaultChecked: true)
        for install in Self.installs {
            for item in Self.sharedItems { try add("\(support)\(install.folder)/\(item)", "\(install.name): \(item)", to: &shared) }
        }
        return groups + [shared]
    }

    public func clean(_ groups: [CleanupGroup], _ context: CleanerContext, progress: Progress) -> [String: CleanResult] {
        let support = context.home + "/Library/Application Support/", caches = context.home + "/Library/Caches/"
        return cleanEntries(groups, progress: progress) { _, entry, result in
            // Asked for every entry, because Chrome may be started while cleaning.
            if let install = Self.installs.first(where: { entry.key.hasPrefix(support + $0.folder + "/") || entry.key.hasPrefix(caches + $0.folder + "/") }),
               !runningApps([install.bundleId]).isEmpty {
                result.fail("\(entry.display): \(install.name) is running; skipped")
                return
            }
            if let user = entry.paths.lazy.compactMap(context.openFiles.user).first {
                result.fail("\(entry.display): in use by \(user); skipped")
                return
            }
            for path in entry.paths {
                guard let item = FileItem(path), item.kind != .link else { continue }
                let failed = result.itemsFailed
                FileWalker.delete(item, &result)
                if result.itemsFailed > failed { return } // a database that stays must keep its journal
            }
        }
    }

    private func add(_ path: String, _ display: String, to group: inout CleanupGroup) throws {
        let items = Self.databaseSuffixes.compactMap { FileItem(path + $0) }.filter { $0.kind == .file || $0.kind == .folder }
        guard !items.isEmpty else { return }
        var tally = FileWalker.Tally()
        for item in items { try FileWalker.measure(item, into: &tally) }
        guard tally.files > 0 else { return }
        group.entries.append(CleanupEntry(key: path, display: display, detail: path, bytes: tally.bytes, files: tally.files, paths: items.map(\.path)))
    }

    /// Profile folders with a label such as "Chrome, Profile 2 (Work)".
    private func profiles(_ root: String, _ install: String) -> [(folder: String, label: String)] {
        let state = FileManager.default.contents(atPath: root + "/Local State").flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        let names = (state?["profile"] as? [String: Any])?["info_cache"] as? [String: Any]
        return FileWalker.folders(root).map(\.name).filter { $0 == "Default" || $0.hasPrefix("Profile ") }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .map { folder in
                let name = (names?[folder] as? [String: Any])?["name"] as? String
                return (folder, "\(install), \(folder)" + (name.map { " (\($0))" } ?? ""))
            }
    }
}
