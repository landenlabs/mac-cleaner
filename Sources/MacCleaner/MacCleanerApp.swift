// Copyright (c) 2026 LanDen Labs - Dennis Lang
import CleanerCore
import SwiftUI

let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"

@main
enum Launcher {
    static func main() {
        // "--scan [page id [project folder...]]" prints what would be found. It never cleans.
        if let i = CommandLine.arguments.firstIndex(of: "--scan") {
            let arguments = CommandLine.arguments.dropFirst(i + 1)
            exit(printScan(only: arguments.first, folders: Array(arguments.dropFirst())))
        }
        MacCleanerApp.main()
    }

    private static func printScan(only id: String?, folders: [String]) -> Int32 {
        let state = AppState.load()
        let modules = ModuleCatalog.all().filter { id == nil || $0.id == id }
        if modules.isEmpty {
            print("Unknown page. Use one of: " + ModuleCatalog.all().map(\.id).joined(separator: ", "))
            return 2
        }
        for module in modules {
            let context = CleanerContext(minFileAge: Double(state.minFileAgeHours) * 3600, hasFullDiskAccess: SystemInfo.hasFullDiskAccess(),
                                         showAll: false, projectFolders: folders.isEmpty ? state.projectFolders : folders)
            let start = Date()
            do {
                let groups = try module.scan(context, progress: { _ in })
                print("\n\(module.title)  (\(String(format: "%.1f", Date().timeIntervalSince(start))) s)")
                for group in groups where !group.entries.isEmpty || group.notice != nil {
                    print("  \(group.name): \(group.entries.count) entries, \(group.totalFiles) files, \(Format.bytes(group.totalBytes))" + (group.notice.map { "  [\($0)]" } ?? ""))
                    for entry in group.entries.sorted(by: { $0.bytes > $1.bytes }).prefix(id == nil ? 0 : 20) {
                        print("      \(Format.bytes(entry.bytes))  \(entry.display)  \(entry.detail)")
                    }
                }
            } catch {
                print("\(module.title): \(error.localizedDescription)")
                return 1
            }
        }
        return 0
    }
}

struct MacCleanerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("MacCleaner", id: "main") { MainView(model: model).frame(minWidth: 900, minHeight: 560) }
            .defaultSize(width: 1200, height: 780)
            .commands {
                CommandGroup(replacing: .appInfo) { Button("About MacCleaner") { openWindow(id: "about") } }
                CommandGroup(replacing: .newItem) {
                    Button("Scan") { Task { await model.scan(model.current) } }.keyboardShortcut("r").disabled(model.busy)
                    Button("Scan All") { Task { await model.scanAll() } }.keyboardShortcut("r", modifiers: [.command, .shift]).disabled(model.busy)
                }
            }
        Window("About MacCleaner", id: "about") { AboutView() }.windowResizability(.contentSize)
        Settings { SettingsView(model: model) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched as a bare binary (swift run) rather than a .app bundle.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
