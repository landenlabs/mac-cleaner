// Copyright (c) 2026 LanDen Labs - Dennis Lang
import CleanerCore
import SwiftUI

/// One module: its groups with checkboxes above, and the items of the selected group below.
struct PageView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let page = model.page
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(page.module.description).lineLimit(2).help(page.module.description)
                Spacer()
                if page.module.supportsShowAll {
                    Toggle("Show All", isOn: Binding(get: { model.state.showAllModules.contains(page.id) }, set: model.setShowAll)).disabled(model.busy)
                }
            }
            .padding(10)
            VSplitView {
                GroupTable(model: model, page: page).frame(minHeight: 160, idealHeight: 380, maxHeight: .infinity)
                EntryPane(model: model, row: page.rows.first { $0.id == page.selectedGroup }, reportsSize: page.module.reportsSize)
                    .frame(minHeight: 120, idealHeight: 260, maxHeight: .infinity)
            }
            .frame(maxHeight: .infinity)
            Divider()
            HStack {
                if model.busy { ProgressView().controlSize(.small) }
                Text(model.status).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(model.selectionText)
            }
            .font(.callout)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
    }
}

private struct GroupTable: View {
    @ObservedObject var model: AppModel
    let page: Page

    var body: some View {
        let selection = Binding(get: { page.selectedGroup }, set: { model.pages[model.pageIndex].selectedGroup = $0 })
        Table(of: GroupRow.self, selection: selection) {
            TableColumn("Cleanup group") { row in
                HStack(spacing: 6) {
                    if !row.group.infoOnly {
                        Toggle("", isOn: Binding(get: { row.checked }, set: { model.setChecked(row.id, $0) }))
                            .toggleStyle(.checkbox).labelsHidden().disabled(!row.canClean || model.busy)
                            .accessibilityLabel(row.group.name)
                    }
                    Text(row.group.name)
                }
                .foregroundStyle(row.canClean || row.group.infoOnly ? .primary : .secondary)
                .help(row.group.description)
            }
            .width(min: 200, ideal: 290)
            TableColumn("Category") { Text($0.group.category) }.width(ideal: 100)
            TableColumn("Items") { row in
                Text((page.module.reportsSize && row.group.totalFiles > 0 ? row.group.totalFiles : row.group.entries.count).formatted())
                    .monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(ideal: 70)
            TableColumn("Size") { row in
                Text(page.module.reportsSize ? Format.bytes(row.group.includedBytes) : "").monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(ideal: 80)
            TableColumn("Last cleaned") { Text($0.lastCleaned) }.width(ideal: 130)
            TableColumn("Status") { row in Text(statusText(row.group)).foregroundStyle(statusColor(row.group)) }.width(ideal: 160)
        } rows: {
            ForEach(PageSection.allCases, id: \.self) { section in
                let rows = page.rows.filter { $0.section == section }
                if !rows.isEmpty {
                    Section("\(section.title) (\(rows.count))") { ForEach(rows) { TableRow($0) } }
                }
            }
        }
    }

    private func statusText(_ group: CleanupGroup) -> String {
        if let notice = group.notice { return notice }
        if group.entries.isEmpty { return "Clean" }
        return switch group.risk {
        case .safe: "Safe"
        case .low: "Low risk"
        case .medium: "Review first"
        case .high: "High risk - review each item"
        }
    }

    private func statusColor(_ group: CleanupGroup) -> Color {
        if group.notice != nil || group.entries.isEmpty { return .secondary }
        return group.risk == .high ? .red : group.risk == .medium ? .orange : .primary
    }
}

private struct EntryRow: Identifiable {
    let entry: CleanupEntry
    let timesCleaned: Int
    let cleaned: String
    var id: String { entry.key }
    var display: String { entry.display }
    var detail: String { entry.detail }
    var bytes: Int64 { entry.bytes }
    var files: Int { entry.files }
}

private struct EntryPane: View {
    private static let maxShown = 5000

    @ObservedObject var model: AppModel
    let row: GroupRow?
    let reportsSize: Bool
    @State private var selection = Set<String>()
    /// Empty means the default order: items you cleaned before come first, then the biggest.
    @State private var order = [KeyPathComparator<EntryRow>]()

    var body: some View {
        let rows = sortedRows
        VStack(alignment: .leading, spacing: 0) {
            // A fixed-size text here would make the window content taller than the window.
            Text(caption).font(.callout).foregroundStyle(.secondary).lineLimit(2).help(caption).padding(8)
            Table(rows, selection: $selection, sortOrder: $order) {
                TableColumn("Item", value: \.display) { item in
                    HStack(spacing: 6) {
                        if let row, !row.group.infoOnly {
                            Toggle("", isOn: Binding(get: { item.entry.included }, set: { model.setIncluded([item.id], in: row.id, $0) }))
                                .toggleStyle(.checkbox).labelsHidden().disabled(model.busy)
                                .accessibilityLabel(item.display)
                        }
                        Text(item.display).lineLimit(1).truncationMode(.middle).help(item.display)
                    }
                }
                .width(min: 240, ideal: 460)
                TableColumn("Size", value: \.bytes) { item in
                    Text(reportsSize && !item.entry.paths.isEmpty ? Format.bytes(item.bytes) : "").monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(ideal: 80)
                TableColumn("Files", value: \.files) { item in
                    Text(reportsSize && item.files > 0 ? item.files.formatted() : "").monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(ideal: 60)
                TableColumn("Cleaned before", value: \.timesCleaned) { Text($0.cleaned) }.width(ideal: 110)
                TableColumn("Details", value: \.detail) { Text($0.detail).lineLimit(1).help($0.detail) }.width(min: 100, ideal: 220)
            }
            .contextMenu(forSelectionType: String.self) { keys in menu(keys) } primaryAction: { reveal($0) }
        }
        .onChange(of: row?.id) { selection = [] }
    }

    private var caption: String {
        guard let row else { return "Select a group to see its items. Uncheck an item to keep it; the app remembers that choice." }
        let count = row.group.entries.count
        return row.group.description + (count > Self.maxShown ? "  (showing the first \(Self.maxShown.formatted()) of \(count.formatted()) items)" : "")
    }

    private var sortedRows: [EntryRow] {
        guard let row else { return [] }
        let history = model.state.groups[row.id]?.entries ?? [:]
        let rows = row.group.entries.map { entry in
            let past = history[entry.key]
            return EntryRow(entry: entry, timesCleaned: past?.timesCleaned ?? 0,
                            cleaned: past.map { "\($0.timesCleaned)x, last \($0.lastCleaned.formatted(date: .numeric, time: .omitted))" } ?? "")
        }
        let sorted = order.isEmpty ? rows.sorted { ($0.timesCleaned, $0.bytes) > ($1.timesCleaned, $1.bytes) } : rows.sorted(using: order)
        return Array(sorted.prefix(Self.maxShown))
    }

    @ViewBuilder
    private func menu(_ keys: Set<String>) -> some View {
        Button("Show in Finder") { reveal(keys) }.disabled(paths(keys).isEmpty)
        Button("Copy") {
            let lines = (row?.group.entries ?? []).filter { keys.contains($0.key) }.map { $0.detail.isEmpty ? $0.display : "\($0.display)\t\($0.detail)" }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
        }
        .disabled(keys.isEmpty)
        if let row, !row.group.infoOnly {
            Divider()
            Button("Check selected items") { model.setIncluded(keys, in: row.id, true) }.disabled(keys.isEmpty || model.busy)
            Button("Uncheck selected items") { model.setIncluded(keys, in: row.id, false) }.disabled(keys.isEmpty || model.busy)
            Button("Check all items in this group") { model.setIncluded(Set(row.group.entries.map(\.key)), in: row.id, true) }.disabled(model.busy)
            Button("Uncheck all items in this group") { model.setIncluded(Set(row.group.entries.map(\.key)), in: row.id, false) }.disabled(model.busy)
        }
    }

    private func paths(_ keys: Set<String>) -> [URL] {
        (row?.group.entries ?? []).filter { keys.contains($0.key) }.compactMap(\.paths.first).filter(FileWalker.exists).map { URL(fileURLWithPath: $0) }
    }

    private func reveal(_ keys: Set<String>) {
        let urls = paths(keys)
        if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
    }
}
