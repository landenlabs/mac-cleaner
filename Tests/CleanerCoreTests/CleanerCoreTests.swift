// Copyright (c) 2026 LanDen Labs - Dennis Lang
import XCTest
@testable import CleanerCore

/// Every test works in its own temporary home folder. Nothing outside it is deleted.
final class CleanerCoreTests: XCTestCase {
    private var home = ""

    override func setUpWithError() throws {
        home = PathPattern.realPath(NSTemporaryDirectory()) + "/MacCleanerTests-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(atPath: home) }

    @discardableResult
    private func file(_ path: String, _ text: String = "x") throws -> String {
        let full = home + "/" + path
        try FileManager.default.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try text.write(toFile: full, atomically: false, encoding: .utf8)
        return full
    }

    private func exists(_ path: String) -> Bool { FileWalker.exists(home + "/" + path) }

    private func context(age: TimeInterval = 0, open: [String: String]? = [:], showAll: Bool = false) -> CleanerContext {
        CleanerContext(minFileAge: age, showAll: showAll, projectFolders: ["~/projects"], home: home, tempDirectory: home + "/tmp",
                       backupDirectory: home + "/backups", openFiles: OpenFiles { open })
    }

    private func rule(_ roots: [String], mode: EntryMode = .children, exclude: [String] = []) -> TempFilesModule {
        TempFilesModule(rules: [FolderRule(id: "t", name: "t", category: "t", description: "", roots: roots, mode: mode, exclude: exclude)])
    }

    private func scan(_ module: CleanerModule, _ context: CleanerContext) throws -> [CleanupGroup] { try module.scan(context, progress: { _ in }) }

    private func names(_ groups: [CleanupGroup], _ id: String) -> [String] {
        (groups.first { $0.id == id }?.entries ?? []).map { String($0.key.dropFirst(home.count + 1)) }.sorted()
    }

    // MARK: Files

    func testBackdatedFileIsNew() throws {
        let path = try file("tmp/old.txt")
        let old = Date(timeIntervalSinceNow: -90 * 86400)
        try FileManager.default.setAttributes([.modificationDate: old, .creationDate: old], ofItemAtPath: path)
        XCTAssertLessThan(FileItem(path)!.modified.timeIntervalSinceNow, -80 * 86400)
        XCTAssertGreaterThan(FileItem(path)!.newest.timeIntervalSinceNow, -60)
        let module = rule(["$TMPDIR"])
        XCTAssertEqual(names(try scan(module, context(age: 3600)), "t"), [])
    }

    func testNewFilesSurviveCleaning() throws {
        try file("tmp/a/b.txt")
        let module = rule(["$TMPDIR"])
        let groups = try scan(module, context(age: 0))
        XCTAssertEqual(names(groups, "t"), ["tmp/a"])
        _ = module.clean(groups, context(age: 3600), progress: { _ in })
        XCTAssertTrue(exists("tmp/a/b.txt"))
        let result = module.clean(groups, context(age: 0), progress: { _ in })["t"]!
        XCTAssertFalse(exists("tmp/a"))
        XCTAssertTrue(exists("tmp"))
        XCTAssertEqual(result.itemsRemoved, 1)
        XCTAssertEqual(result.cleanedKeys, [home + "/tmp/a"])
    }

    func testLinksAreNeverFollowed() throws {
        try file("precious/keep.txt")
        try file("tmp/a/x.txt")
        try FileManager.default.createSymbolicLink(atPath: home + "/tmp/a/link", withDestinationPath: home + "/precious")
        try FileManager.default.createSymbolicLink(atPath: home + "/tmp/top", withDestinationPath: home + "/precious")
        let module = rule(["$TMPDIR"])
        _ = module.clean(try scan(module, context()), context(), progress: { _ in })
        XCTAssertFalse(exists("tmp/a"))
        XCTAssertFalse(exists("tmp/top"))
        XCTAssertTrue(exists("precious/keep.txt"))
        // A root that is itself a link is not used.
        try FileManager.default.createSymbolicLink(atPath: home + "/cache", withDestinationPath: home + "/precious")
        XCTAssertEqual(names(try scan(rule(["~/cache"]), context()), "t"), [])
    }

    func testOpenFilesAreSkipped() throws {
        let path = try file("tmp/a/deep/x.txt")
        try file("tmp/ab/y.txt")
        let module = rule(["$TMPDIR"])
        let groups = try scan(module, context())
        let result = module.clean(groups, context(open: [path: "Busy"]), progress: { _ in })["t"]!
        XCTAssertTrue(exists("tmp/a/deep/x.txt"))
        XCTAssertFalse(exists("tmp/ab"))
        XCTAssertEqual(result.itemsFailed, 1)
    }

    func testNothingIsDeletedWhenOpenFilesAreUnknown() throws {
        try file("tmp/a/x.txt")
        let module = rule(["$TMPDIR"])
        _ = module.clean(try scan(module, context()), context(open: nil), progress: { _ in })
        XCTAssertTrue(exists("tmp/a/x.txt"))
    }

    func testLsofSeesARealOpenFile() throws {
        let path = try file("tmp/open dir/ü x.txt")
        let other = Process()
        other.executableURL = URL(fileURLWithPath: "/usr/bin/tail")
        other.arguments = ["-f", path]
        let output = Pipe()
        other.standardOutput = output
        try other.run()
        defer { other.terminate() }
        _ = output.fileHandleForReading.availableData // it has opened the file once it prints it
        let open = OpenFiles()
        XCTAssertTrue(open.isKnown)
        XCTAssertEqual(open.user(of: home + "/tmp/open dir"), "tail")
        XCTAssertNil(open.user(of: home + "/tmp/open"))
    }

    func testExcludedAndUncheckedItemsStay() throws {
        try file("tmp/keep/x")
        try file("tmp/unchecked/x")
        try file("tmp/go/x")
        let module = rule(["$TMPDIR"], exclude: ["keep"])
        var groups = try scan(module, context())
        XCTAssertEqual(names(groups, "t"), ["tmp/go", "tmp/unchecked"])
        for i in groups[0].entries.indices where groups[0].entries[i].key.hasSuffix("unchecked") { groups[0].entries[i].included = false }
        _ = module.clean(groups, context(), progress: { _ in })
        XCTAssertTrue(exists("tmp/keep/x") && exists("tmp/unchecked/x"))
        XCTAssertFalse(exists("tmp/go"))
    }

    func testPatterns() throws {
        try file("Library/Application Support/Code/GPUCache/x")
        try file("Library/Application Support/Slack/GPUCache/x")
        try file("Library/Application Support/discord/GPUCache/x")
        try file("Library/Application Support/Claude/GPUCache/x")
        try file("Library/Application Support/Signal/GPUCache/x")
        let all = try scan(TempFilesModule(), context())
        XCTAssertEqual(names(all, "app.electron"), ["Claude", "Signal", "discord"].map { "Library/Application Support/\($0)/GPUCache" })
        XCTAssertEqual(names(all, "app.vscode"), ["Library/Application Support/Code/GPUCache"])
        XCTAssertEqual(names(all, "app.slack"), ["Library/Application Support/Slack/GPUCache"])
    }

    func testFullDiskGroupsAreBlocked() throws {
        try file(".Trash/x")
        let trash = try scan(TempFilesModule(), context()).first { $0.id == "mac.trash" }!
        XCTAssertFalse(trash.available)
        XCTAssertTrue(trash.entries.isEmpty)
    }

    func testRuleIdsAreUnique() {
        let ids = TempRuleCatalog.all.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count)
    }

    // MARK: Build output

    func testBuildOutput() throws {
        // Offered
        try file("projects/swift/Package.swift"); try file("projects/swift/.build/workspace-state.json")
        try file("projects/swift/.build/checkouts/dep/.git/HEAD")
        try file("projects/node/package.json"); try file("projects/node/package-lock.json"); try file("projects/node/node_modules/a/index.js")
        try file("projects/py/a.py"); try file("projects/py/__pycache__/a.pyc")
        try file("projects/py/requirements.txt"); try file("projects/py/.venv/pyvenv.cfg", "home = /nowhere/bin\n"); try file("projects/py/.venv/lib/b.py")
        try file("projects/py/.venv/lib/__pycache__/b.pyc")
        try file("projects/py/build/app/Analysis-00.toc"); try file("projects/py/build/app/PYZ-00.toc")
        try file("projects/gradle/build.gradle"); try file("projects/gradle/build/outputs/a.apk")
        // Kept
        try file("projects/installed/package.json"); try file("projects/installed/node_modules/a/index.js") // no lock file
        try file("projects/py2/b.py"); try file("projects/py2/__pycache__/notes.txt"); try file("projects/py2/__pycache__/b.pyc")
        try file("projects/py2/requirements.txt"); try file("projects/py2/env/settings.txt")
        try file("projects/hand/build/script.sh"); try file("projects/hand/build.gradle")
        try file("projects/repo/Cargo.toml"); try file("projects/repo/target/CACHEDIR.TAG"); try file("projects/repo/target/work/.git/HEAD")
        try file("projects/cs/a.csproj"); try file("projects/cs/bin/Debug/a.dll"); try file("projects/cs/bin/tool.sh")

        let module = BuildOutputModule()
        let groups = try scan(module, context())
        XCTAssertEqual(groups.flatMap(\.entries).map { String($0.key.dropFirst(home.count + 10)) }.sorted(), [
            "gradle/build", "node/node_modules", "py/.venv", "py/__pycache__", "py/build/app", "swift/.build",
        ])
        XCTAssertTrue(groups.first { $0.id == "build.venv" }!.entries[0].detail.contains("Broken"))
        XCTAssertTrue(try scan(module, context(age: 3600)).allSatisfy { $0.entries.isEmpty })

        // Committed after the scan: must be checked again.
        try file("projects/gradle/build/outputs/.git/HEAD")
        let results = module.clean(groups, context(), progress: { _ in })
        XCTAssertTrue(exists("projects/gradle/build/outputs/a.apk"))
        XCTAssertEqual(results["build.gradle"]?.itemsFailed, 1)
        XCTAssertFalse(exists("projects/node/node_modules") || exists("projects/swift/.build") || exists("projects/py/.venv"))
        XCTAssertTrue(exists("projects/node/package.json") && exists("projects/py/a.py") && exists("projects/cs/bin/tool.sh"))
    }

    func testGitTrackedFoldersAreKept() throws {
        for name in ["tracked", "Untracked"] {
            try file("projects/repo/\(name)/pom.xml")
            try file("projects/repo/\(name)/target/classes/A.class")
        }
        let repo = home + "/projects/repo"
        XCTAssertEqual(SystemInfo.run("/usr/bin/git", ["-C", repo, "init", "-q"])?.status, 0)
        XCTAssertEqual(SystemInfo.run("/usr/bin/git", ["-C", repo, "add", "-f", "tracked"])?.status, 0)
        XCTAssertEqual(names(try scan(BuildOutputModule(), context()), "build.maven"), ["projects/repo/Untracked/target"])
        // A repository git can't read: keep everything.
        try FileManager.default.removeItem(atPath: repo + "/.git/HEAD")
        XCTAssertEqual(names(try scan(BuildOutputModule(), context()), "build.maven"), [])
    }

    // MARK: Other modules

    func testIdeVersions() throws {
        let google = "Library/Caches/Google/"
        try file("Apps/Studio.app/Contents/Resources/product-info.json", #"{"dataDirectoryName":"AndroidStudio2026.10.1"}"#)
        for version in ["2026.2.1", "2026.10.1"] {
            try file("\(google)AndroidStudio\(version)/.home", home + "/Apps/Studio.app/Contents")
            try file("\(google)AndroidStudio\(version)/caches/x")
            try file("\(google)AndroidStudio\(version)/LocalHistory/x")
        }
        try file("\(google)Chrome/x")
        let module = IdeVersionsModule()
        let groups = try scan(module, context())
        XCTAssertEqual(names(groups, "ide.old.caches"), [google + "AndroidStudio2026.2.1"])
        XCTAssertEqual(names(groups, "ide.old.history"), [google + "AndroidStudio2026.2.1/LocalHistory"])
        _ = module.clean([groups[0]], context(), progress: { _ in })
        XCTAssertFalse(exists(google + "AndroidStudio2026.2.1/caches"))
        XCTAssertTrue(exists(google + "AndroidStudio2026.2.1/LocalHistory/x"))
        XCTAssertTrue(exists(google + "AndroidStudio2026.10.1/caches/x"))
    }

    func testChrome() throws {
        let profile = "Library/Application Support/Google/Chrome/Default/"
        for name in ["History", "History-journal", "Cookies", "Bookmarks", "Login Data", "GPUCache/x"] { try file(profile + name) }
        try file("Library/Caches/Google/Chrome/Default/Cache/x")
        let running = ChromeModule { _ in ["Google Chrome"] }, quit = ChromeModule { _ in [] }
        let groups = try scan(quit, context())
        XCTAssertFalse(groups.flatMap(\.entries).flatMap(\.paths).contains { $0.contains("Bookmarks") || $0.contains("Login Data") })
        XCTAssertEqual(names(groups, "chrome.cache").count, 2)

        let refused = running.clean(groups, context(), progress: { _ in })
        XCTAssertTrue(refused.values.allSatisfy { $0.itemsRemoved == 0 })
        XCTAssertTrue(exists(profile + "History"))

        _ = quit.clean(groups.filter { $0.id == "chrome.history" }, context(), progress: { _ in })
        XCTAssertFalse(exists(profile + "History") || exists(profile + "History-journal"))
        XCTAssertTrue(exists(profile + "Cookies") && exists(profile + "Bookmarks"))
    }

    func testLeftovers() throws {
        try file("Library/Application Support/com.gone.app/x")
        try file("Library/Application Support/com.here.other/x")
        try file("Library/Application Support/com.apple.thing/x")
        try file("Library/Application Support/Named App/x")
        // New files: the 30-day rule keeps them.
        XCTAssertEqual(names(try scan(AppLeftoversModule { _ in ["com.here.app"] }, context()), "leftover.support"), [])
        let unknown = try scan(AppLeftoversModule { _ in nil }, context())
        XCTAssertTrue(unknown.allSatisfy { !$0.available && $0.entries.isEmpty })
        XCTAssertEqual(AppLeftoversModule.vendor("2BUA8C4S2C.com.1password.helper"), "com.1password")
        XCTAssertEqual(AppLeftoversModule.vendor("group.com.vendor.app"), "com.vendor")

        // An app installed after the scan.
        var group = CleanupGroup(id: "leftover.support", name: "", category: "", description: "")
        group.entries = [CleanupEntry(key: home + "/Library/Application Support/com.gone.app")]
        let result = AppLeftoversModule { _ in ["com.gone.new"] }.clean([group], context(), progress: { _ in })
        XCTAssertEqual(result["leftover.support"]?.itemsFailed, 1)
        XCTAssertTrue(exists("Library/Application Support/com.gone.app/x"))
    }

    func testStartup() throws {
        func agent(_ label: String, _ program: String) throws {
            let data = try PropertyListSerialization.data(fromPropertyList: ["Label": label, "ProgramArguments": [program, "-x"]], format: .xml, options: 0)
            try file("Library/LaunchAgents/\(label).plist", String(decoding: data, as: UTF8.self))
        }
        try agent("good", "/bin/ls")
        try agent("bad", "/nowhere/tool")
        try agent("relative", "tool")
        try agent("unplugged", "/Volumes/NotConnected-\(UUID().uuidString)/tool")
        let module = StartupModule(systemFolders: [], unload: false)
        let groups = try scan(module, context(showAll: true))
        XCTAssertEqual(names(groups, "startup.agents"), ["Library/LaunchAgents/bad.plist"])
        XCTAssertEqual(groups.last?.entries.count, 4)
        _ = module.clean(groups, context(), progress: { _ in })
        XCTAssertFalse(exists("Library/LaunchAgents/bad.plist"))
        XCTAssertTrue(exists("Library/LaunchAgents/good.plist"))
        let backups = FileWalker.folders(home + "/backups")
        XCTAssertEqual(backups.count, 1)
        XCTAssertTrue(FileWalker.exists(backups[0].path + "/bad.plist"))
    }

    // MARK: State

    func testState() throws {
        var state = AppState()
        let group = CleanupGroup(id: "g", name: "g", category: "", description: "")
        XCTAssertFalse(state.resolveChecked(group))
        var result = CleanResult()
        result.cleanedKeys = (0..<600).map { "k\($0)" }
        state.record("g", result)
        XCTAssertTrue(state.resolveChecked(group))
        XCTAssertEqual(state.groups["g"]?.entries.count, 500)
        state.groups["g"]?.checked = false
        XCTAssertFalse(state.resolveChecked(group))
        state.excluded = ["a"]
        let path = home + "/data/state.json"
        try state.save(path)
        XCTAssertEqual(AppState.load(path).excluded, ["a"])
        try "{\"minFileAgeHours\": 72}".write(toFile: path, atomically: true, encoding: .utf8)
        XCTAssertEqual(AppState.load(path).minFileAgeHours, 72)
        try "broken".write(toFile: path, atomically: true, encoding: .utf8)
        XCTAssertEqual(AppState.load(path).minFileAgeHours, 24)
        XCTAssertTrue(FileWalker.exists(path + ".bad"))
    }
}
