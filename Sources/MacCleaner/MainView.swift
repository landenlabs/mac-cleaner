// Copyright (c) 2026 LanDen Labs - Dennis Lang
import CleanerCore
import SwiftUI

struct MainView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { model.current }, set: { if let id = $0 { model.current = id } })) {
                Section("Clean") { links(reportOnly: false) }
                Section("Status") { links(reportOnly: true) }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
            .safeAreaInset(edge: .bottom) {
                if !model.hasFullDiskAccess {
                    Button { model.openFullDiskSettings() } label: {
                        Label { Text("Needs Full Disk Access...") } icon: { Circle().fill(.purple).frame(width: 8, height: 8) }
                    }
                    .buttonStyle(.plain)
                    .padding(10)
                    .help("Some items on the marked pages can't be read. Opens System Settings, where you can add MacCleaner. Restart it afterwards.")
                }
            }
        } detail: {
            PageView(model: model)
                .navigationTitle(model.page.module.title)
                .toolbar { toolbar }
        }
        .onAppear { model.scanIfNeeded() }
        .sheet(item: $model.notice) { DialogView(notice: $0) }
        .background(
            // Two sheets on the same view can get in each other's way.
            Color.clear.sheet(item: $model.pendingClean) { question in
                DialogView(notice: question, action: "Clean") { Task { await model.clean() } }
            }
        )
        .preferredColorScheme(model.state.theme == "dark" ? .dark : model.state.theme == "light" ? .light : nil)
    }

    private func links(reportOnly: Bool) -> some View {
        ForEach(model.pages.filter { $0.module.reportOnly == reportOnly }) { page in
            HStack {
                Label(page.module.title, systemImage: page.module.symbol)
                Spacer()
                if let note = page.module.fullDiskNote, !model.hasFullDiskAccess {
                    Circle().fill(.purple).frame(width: 7, height: 7).help("Needs Full Disk Access: \(note)")
                }
            }
            .tag(page.id)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            Button("Scan") { Task { await model.scan(model.current) } }.disabled(model.busy).help("Scan this page (⌘R)")
            Button("Scan All") { Task { await model.scanAll() } }.disabled(model.busy).help("Scan every page")
            Button("Clean Selected") { model.askToClean() }.bold().disabled(model.busy || model.page.toClean.isEmpty)
            Button("Cancel") { model.cancel() }.disabled(!model.busy)
        }
        ToolbarItemGroup {
            Menu("Select") {
                Button("Select All") { model.setAllChecked(true) }.help("High-risk groups are left as they are")
                Button("Select None") { model.setAllChecked(false) }
            }
            .disabled(model.busy || model.page.module.reportOnly)
            Menu("Keep newer than: \(AppModel.ages.first { $0.1 == model.state.minFileAgeHours }?.0 ?? "\(model.state.minFileAgeHours) hours")") {
                Picker("Keep files newer than", selection: Binding(get: { model.state.minFileAgeHours }, set: model.setAge)) {
                    ForEach(AppModel.ages, id: \.1) { Text($0.0).tag($0.1) }
                }
                .pickerStyle(.inline)
            }
            .disabled(model.busy)
            .help("Temporary files and build output changed more recently than this are kept")
            Button("Backups") { model.openBackups() }.help("Open the folder with removed launch agents")
        }
    }
}
