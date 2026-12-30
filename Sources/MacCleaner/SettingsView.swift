// Copyright (c) 2026 LanDen Labs - Dennis Lang
import CleanerCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State private var selection = Set<String>()

    var body: some View {
        Form {
            Picker("Appearance", selection: Binding(get: { model.state.theme }, set: { model.state.theme = $0; model.save() })) {
                Text("System").tag("system")
                Text("Light").tag("light")
                Text("Dark").tag("dark")
            }
            Section("Project folders to search for build output") {
                List(model.state.projectFolders, id: \.self, selection: $selection) { Text($0) }.frame(height: 160)
                HStack {
                    Button("Add...") { add() }
                    Button("Remove") {
                        model.setProjectFolders(model.state.projectFolders.filter { !selection.contains($0) })
                        selection = []
                    }
                    .disabled(selection.isEmpty)
                }
                .disabled(model.busy)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 380)
    }

    private func add() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        let added = panel.urls.map(\.path).filter { !model.state.projectFolders.contains($0) }
        model.setProjectFolders(model.state.projectFolders + added)
    }
}

struct AboutView: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
            Text("MacCleaner").font(.title).bold()
            Text("v\(appVersion)").foregroundStyle(.secondary)
            Text("Copyright © 2026 LanDen Labs - Dennis Lang")
            Link("landenlabs.com", destination: URL(string: "https://landenlabs.com")!)
            Link("WinCleaner, the Windows version", destination: URL(string: "https://github.com/landenlabs/cs-WinCleaner")!)
            Text("Apache License 2.0. Collects no data and makes no internet connections.").font(.callout).foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(width: 420)
    }
}
