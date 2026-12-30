// Copyright (c) 2026 LanDen Labs - Dennis Lang
import CleanerCore
import SwiftUI

/// Where a group is shown. Decided after a scan, so rows don't jump while you check them.
enum PageSection: Int, CaseIterable {
    case info, recent, recommended, optional, blocked, empty

    var title: String {
        switch self {
        case .info: "Information only"
        case .recent: "Recent cleanups"
        case .recommended: "Recommended"
        case .optional: "Optional - review before cleaning"
        case .blocked: "Not available now"
        case .empty: "Nothing found"
        }
    }
}

struct GroupRow: Identifiable {
    var group: CleanupGroup
    let section: PageSection
    var checked: Bool
    let lastCleaned: String
    var id: String { group.id }
    var canClean: Bool { group.available && !group.entries.isEmpty }
}

struct Page: Identifiable {
    let module: CleanerModule
    var rows: [GroupRow] = []
    var hasScanned = false
    var selectedGroup: String?
    var id: String { module.id }
    var toClean: [CleanupGroup] { rows.filter { $0.checked && $0.canClean && !$0.group.included.isEmpty }.map(\.group) }
}

struct Notice: Identifiable {
    let id = UUID()
    let title: String
    let text: String
}

@MainActor
final class AppModel: ObservableObject {
    @Published var state = AppState.load()
    @Published var pages = ModuleCatalog.all().map { Page(module: $0) }
    @Published var current = "tempfiles" {
        didSet { if current != oldValue { scanIfNeeded() } }
    }
    @Published private(set) var busy = false
    @Published private(set) var status = "Ready"
    @Published private(set) var hasFullDiskAccess = SystemInfo.hasFullDiskAccess()
    @Published var notice: Notice?
    @Published var pendingClean: Notice?
    private var cancelWork: (() -> Void)?

    static let ages = [("Any age", 0), ("1 hour", 1), ("24 hours", 24), ("3 days", 72), ("7 days", 168), ("30 days", 720)]

    var pageIndex: Int { pages.firstIndex { $0.id == current } ?? 0 }
    var page: Page { pages[pageIndex] }

    var selectionText: String {
        let groups = page.toClean
        if page.module.reportOnly { return "" }
        if groups.isEmpty { return "Nothing selected" }
        let count = "\(groups.count) group\(groups.count == 1 ? "" : "s")"
        return page.module.reportsSize ? "Selected: \(Format.bytes(groups.reduce(0) { $0 + $1.includedBytes })) in \(count)"
            : "Selected: \(groups.reduce(0) { $0 + $1.included.count }) items in \(count)"
    }

    // MARK: Scanning

    func scanIfNeeded() {
        if !busy, !page.hasScanned { Task { await scan(current) } }
    }

    func scanAll() async {
        for id in pages.map(\.id) { if await !scan(id) { return } }
    }

    /// Returns false when the scan was cancelled or another task is running.
    @discardableResult
    func scan(_ id: String) async -> Bool {
        guard !busy, let index = pages.firstIndex(where: { $0.id == id }) else { return false }
        let module = pages[index].module
        let start = Date()
        begin("Scanning \(module.title)...")
        hasFullDiskAccess = SystemInfo.hasFullDiskAccess()
        let context = newContext(module), progress = reporter()
        let work = Task.detached(priority: .userInitiated) { try module.scan(context, progress: progress) }
        cancelWork = { work.cancel() }
        let result = await work.result
        busy = false
        switch result {
        case .success(let groups):
            show(groups, on: index)
            let found = groups.filter { !$0.entries.isEmpty && !$0.infoOnly }
            let time = String(format: "%.1f s", Date().timeIntervalSince(start))
            if module.reportOnly {
                status = "\(module.title): listed \(groups.reduce(0) { $0 + $1.entries.count }) items (\(time))"
            } else {
                let amount = module.reportsSize ? Format.bytes(found.reduce(0) { $0 + $1.totalBytes }) : "\(found.reduce(0) { $0 + $1.entries.count }) items"
                status = "\(module.title): found \(amount) in \(found.count) groups (\(time))"
            }
            // The user may have changed pages meanwhile.
            if id != current { scanIfNeeded() }
            return true
        case .failure(let error):
            status = error is CancellationError ? "Scan cancelled" : "Scan failed: \(error.localizedDescription)"
            return false
        }
    }

    func cancel() { cancelWork?() }

    private func begin(_ text: String) {
        busy = true
        status = text
    }

    /// Progress comes from a background task, often. Late reports must not replace the final status.
    private func reporter() -> CleanerCore.Progress {
        { [weak self] text in Task { @MainActor in if self?.busy == true { self?.status = text } } }
    }

    private func newContext(_ module: CleanerModule) -> CleanerContext {
        CleanerContext(minFileAge: Double(state.minFileAgeHours) * 3600, hasFullDiskAccess: hasFullDiskAccess,
                       showAll: state.showAllModules.contains(module.id), projectFolders: state.projectFolders)
    }

    private func show(_ groups: [CleanupGroup], on index: Int) {
        var rows = groups.map { group -> GroupRow in
            var group = group
            for i in group.entries.indices { group.entries[i].included = !state.excluded.contains(group.entries[i].key) }
            let history = state.groups[group.id]
            let checked = state.resolveChecked(group)
            let section: PageSection = group.infoOnly ? .info : !group.available ? .blocked : group.entries.isEmpty ? .empty
                : (history?.timesCleaned ?? 0) > 0 ? .recent : checked ? .recommended : .optional
            let last = history?.lastCleaned.map { "\($0.formatted(date: .numeric, time: .shortened)) (\(history!.timesCleaned)x)" }
            return GroupRow(group: group, section: section, checked: checked && group.available && !group.entries.isEmpty,
                            lastCleaned: group.infoOnly ? "" : last ?? "Never")
        }
        let bySize = pages[index].module.reportsSize
        if !pages[index].module.reportOnly {
            rows.sort { a, b in
                let x = state.groups[a.id]?.timesCleaned ?? 0, y = state.groups[b.id]?.timesCleaned ?? 0
                if x != y { return x > y }
                return bySize ? a.group.totalBytes > b.group.totalBytes : a.group.entries.count > b.group.entries.count
            }
        }
        pages[index].rows = rows
        pages[index].hasScanned = true
        if !rows.contains(where: { $0.id == pages[index].selectedGroup }) { pages[index].selectedGroup = nil }
    }

    // MARK: Choices

    func setChecked(_ groupId: String, _ checked: Bool) {
        guard let row = pages[pageIndex].rows.firstIndex(where: { $0.id == groupId }), pages[pageIndex].rows[row].canClean else { return }
        pages[pageIndex].rows[row].checked = checked
        state.groups[groupId, default: GroupHistory()].checked = checked
        save()
    }

    func setAllChecked(_ checked: Bool) {
        for row in pages[pageIndex].rows where row.canClean {
            // "Select all" leaves the risky groups to the user.
            if !checked || row.group.risk < .high { setChecked(row.id, checked) }
        }
    }

    func setIncluded(_ keys: Set<String>, in groupId: String, _ included: Bool) {
        guard let row = pages[pageIndex].rows.firstIndex(where: { $0.id == groupId }) else { return }
        for i in pages[pageIndex].rows[row].group.entries.indices {
            let key = pages[pageIndex].rows[row].group.entries[i].key
            guard keys.contains(key) else { continue }
            pages[pageIndex].rows[row].group.entries[i].included = included
            if included { state.excluded.remove(key) } else { state.excluded.insert(key) }
        }
        save()
    }

    func setShowAll(_ on: Bool) {
        if on { state.showAllModules.insert(current) } else { state.showAllModules.remove(current) }
        save()
        Task { await scan(current) }
    }

    func setAge(_ hours: Int) {
        state.minFileAgeHours = hours
        save()
        // What was found depends on the age.
        for i in pages.indices { pages[i].hasScanned = false }
        scanIfNeeded()
    }

    func setProjectFolders(_ folders: [String]) {
        state.projectFolders = folders
        save()
        if let i = pages.firstIndex(where: { $0.id == "buildoutput" }) { pages[i].hasScanned = false }
        scanIfNeeded()
    }

    func save() {
        do { try state.save() } catch { status = "Settings couldn't be saved: \(error.localizedDescription)" }
    }

    // MARK: Cleaning

    func askToClean() {
        guard !busy, !page.module.reportOnly else { return }
        let module = page.module, groups = page.toClean
        guard !groups.isEmpty else {
            notice = Notice(title: "Nothing is selected", text: "Check one or more groups first.")
            return
        }
        var lines = groups.map { group in
            "• \(group.name): " + (module.reportsSize ? "\(Format.bytes(group.includedBytes)) (\(group.includedFiles.formatted()) files)" : "\(group.included.count) item(s)")
        }
        let risky = groups.filter { $0.risk >= .medium }
        if !risky.isEmpty { lines += ["", "Review first: \(risky.map(\.name).joined(separator: ", "))."] }
        if let warning = module.cleanWarning(groups) { lines += ["", warning] }
        lines += ["", module.disposal]
        pendingClean = Notice(title: "Clean \(groups.count == 1 ? "this group" : "these \(groups.count) groups") in \(module.title)?", text: lines.joined(separator: "\n"))
    }

    func clean() async {
        guard !busy else { return }
        let module = page.module, groups = page.toClean, context = newContext(module), progress = reporter()
        begin("Cleaning \(module.title)...")
        let work = Task.detached(priority: .userInitiated) { () -> ([String: CleanResult], Bool) in
            (module.clean(groups, context, progress: progress), Task.isCancelled)
        }
        cancelWork = { work.cancel() }
        let (results, cancelled) = await work.value
        busy = false

        var total = CleanResult()
        for (id, result) in results {
            total.add(result)
            if result.itemsRemoved > 0 { state.record(id, result) }
        }
        state.addLog(CleanupLogRecord(module: module.id, groups: groups.count, result: total))
        save()

        var lines = [module.reportsSize ? "\(Format.bytes(total.bytesFreed)) cleaned, \(total.itemsRemoved.formatted()) items removed." : "\(total.itemsRemoved) items removed."]
        if total.itemsFailed > 0 {
            lines += ["\(total.itemsFailed.formatted()) items were skipped:"] + total.errors.prefix(8)
            if total.itemsFailed > 8 { lines.append("...") }
        }
        await scan(module.id)
        notice = Notice(title: cancelled ? "Cleaning cancelled" : "Cleaning finished", text: lines.joined(separator: "\n"))
    }

    // MARK: Other programs

    func openBackups() {
        try? FileManager.default.createDirectory(atPath: SystemInfo.backupDirectory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(URL(fileURLWithPath: SystemInfo.backupDirectory))
    }

    func openFullDiskSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }
}
