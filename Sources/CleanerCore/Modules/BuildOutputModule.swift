// Copyright (c) 2026 LanDen Labs - Dennis Lang
import Foundation

/// Finds build output in the project folders listed in Settings. A folder is offered only when the matching
/// project file is next to it (PyInstaller folders are known by their contents alone), it holds what that tool
/// generates, and git tracks nothing inside it.
public struct BuildOutputModule: CleanerModule {
    private struct Kind {
        let id, name, description: String
        /// Names the output folder may have.
        let folders: [String]
        /// One of these must be next to the folder. Empty when the contents are proof enough.
        let projects: [String]
        /// One of these must be directly inside it.
        let contents: [String]
        /// Everything directly inside must match `contents`.
        var strict = false
        /// One of these must be directly inside it as well.
        var alsoContents = [String]()
        /// Also needs one of these next to it, unless it is in a git repository.
        var proofOfProject = [String]()
        /// Kinds with the same id share one group, so they must have the same risk.
        var risk = RiskLevel.medium
    }

    private static let dotNet = ["*.csproj", "*.vbproj", "*.fsproj"]
    private static let configurations = ["Debug", "Release", "x64", "x86", "ARM64", "AnyCPU", "Any CPU", "publish", ".DS_Store"]
    private static let gradle = ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"]
    private static let python = ["pyproject.toml", "setup.py", "setup.cfg", "requirements*.txt", "Pipfile", "tox.ini", "noxfile.py"]

    private static let dotNetText = "Programs and temporary files built by dotnet. The next build makes them again."
    private static let gradleText = "Output and project caches of Gradle and Android builds, including built APK and AAB files. The next build makes them again."
    private static let venvText = "Python environments and the packages installed in them (.venv, .tox, .nox). Create the environment and install "
        + "the packages again before you use the project. Packages missing from its requirements file are lost."

    private static let kinds = [
        Kind(id: "build.swift", name: "Swift package build output (.build)", description: "Output and downloaded packages of Swift Package Manager. The next build makes them again.",
             folders: [".build"], projects: ["Package.swift"],
             contents: ["workspace-state.json", "debug", "release", "checkouts", "*-apple-macosx*", "*.yaml"]),
        Kind(id: "build.xcode", name: "Xcode build folders", description: "Build output that Xcode or xcodebuild put in the project folder, including built apps. The next build makes it again.",
             folders: ["build", "DerivedData"], projects: ["*.xcodeproj", "*.xcworkspace"],
             contents: ["XCBuildData", "ModuleCache.noindex", "Intermediates.noindex", "SDKStatCaches.noindex"]),
        Kind(id: "build.pods", name: "CocoaPods packages (Pods)", description: "Packages installed by CocoaPods. Run \"pod install\" again before you build the project.",
             folders: ["Pods"], projects: ["Podfile.lock"], contents: ["Manifest.lock"]),
        Kind(id: "build.node", name: "Node.js packages (node_modules)", description: "Packages installed by npm, yarn or pnpm. Run the install command again before you use the project.",
             folders: ["node_modules"], projects: ["package.json"], contents: ["*"],
             // Installed programs hold package.json and node_modules too, but no lock file.
             proofOfProject: ["package-lock.json", "npm-shrinkwrap.json", "yarn.lock", "pnpm-lock.yaml", "bun.lock", "bun.lockb"]),
        Kind(id: "build.gradle", name: "Gradle and Android build output", description: gradleText, folders: ["build"], projects: gradle,
             contents: ["intermediates", "outputs", "generated", "classes", "libs", "tmp", "reports", "kotlin"]),
        Kind(id: "build.gradle", name: "Gradle and Android build output", description: gradleText, folders: [".gradle"], projects: gradle, contents: ["*"]),
        Kind(id: "build.maven", name: "Maven build output (target)", description: "Classes and packages built by Maven. The next build makes them again.",
             folders: ["target"], projects: ["pom.xml"],
             contents: ["classes", "test-classes", "maven-status", "maven-archiver", "generated-sources", "surefire-reports"]),
        Kind(id: "build.cargo", name: "Rust build output (target)", description: "Output of Cargo builds. The next build makes it again.",
             folders: ["target"], projects: ["Cargo.toml"], contents: [".rustc_info.json", "CACHEDIR.TAG"]),
        Kind(id: "build.cmake", name: "CMake build folders",
             description: "Folders CMake generated. Configure the project again before the next build; options you typed by hand are lost.",
             folders: ["build", "out", "cmake-build-*"], projects: ["CMakeLists.txt"], contents: ["CMakeCache.txt"]),
        // Strict: a bin folder with loose files may hold hand-made scripts.
        Kind(id: "build.dotnet", name: ".NET build output (bin, obj)", description: dotNetText, folders: ["bin"], projects: dotNet, contents: configurations, strict: true),
        Kind(id: "build.dotnet", name: ".NET build output (bin, obj)", description: dotNetText, folders: ["obj"], projects: dotNet,
             contents: ["Debug", "Release", "project.assets.json", "*.nuget.*"]),
        Kind(id: "build.pycache", name: "Python bytecode (__pycache__)", description: "Compiled copies of Python files. Python makes them again when it runs the program.",
             folders: ["__pycache__"], projects: ["*.py"], contents: ["*.pyc", ".DS_Store"], strict: true, risk: .low),
        Kind(id: "build.pytools", name: "Python tool caches", description: "Caches of pytest, mypy and Ruff. The tools make them again.",
             folders: [".pytest_cache", ".mypy_cache", ".ruff_cache"], projects: python + ["*.py"], contents: ["*"], risk: .low),
        Kind(id: "build.venv", name: "Python virtual environments", description: venvText, folders: [".venv", "venv", "env"], projects: python, contents: ["pyvenv.cfg"]),
        Kind(id: "build.venv", name: "Python virtual environments", description: venvText, folders: [".tox", ".nox"], projects: python + ["*.py"], contents: ["*"]),
        // Last, because it accepts any folder name. The program itself goes to dist, which is never offered.
        Kind(id: "build.pyinstaller", name: "PyInstaller work folders",
             description: "Temporary files of PyInstaller builds. The finished programs in dist are kept. The next build makes these again.",
             folders: ["*"], projects: [], contents: ["Analysis-*.toc"], alsoContents: ["PYZ-*.toc", "PKG-*.toc", "EXE-*.toc"], risk: .low),
    ]

    public init() {}

    public let id = "buildoutput"
    public let title = "Build Output"
    public let symbol = "hammer"
    public let description = "Files that compilers and package managers made in your project folders, and can make again. Choose the folders in Settings."

    public func cleanWarning(_ groups: [CleanupGroup]) -> String? {
        let running = RunningApps.find(["com.apple.dt.Xcode", "com.microsoft.VSCode"] + RunningApps.ides)
        return running.isEmpty ? nil
            : "\(running.joined(separator: ", ")) is running. Close the projects you clean first, or folders in use are skipped and others may be written again."
    }

    public func scan(_ context: CleanerContext, progress: Progress) throws -> [CleanupGroup] {
        var groups = [CleanupGroup]()
        for kind in Self.kinds where !groups.contains(where: { $0.id == kind.id }) {
            groups.append(CleanupGroup(
                id: kind.id, name: kind.name, category: "Projects",
                description: kind.description + " Folders with files tracked by git, or changed more recently than the age set in the toolbar, are not listed.",
                risk: kind.risk, notice: context.projectFolders.isEmpty ? "Add your project folders in Settings" : nil))
        }
        let git = GitFiles()
        var seen = Set<String>() // folders in Settings may overlap
        var pending = context.projectFolders.map { PathPattern.realPath(PathPattern.resolve($0, home: context.home)) }.filter { FileItem($0)?.kind == .folder }
        while let folder = pending.popLast() {
            try Task.checkCancellation()
            guard seen.insert(folder).inserted, let items = FileWalker.children(folder) else { continue }
            if Self.isPythonEnvironment(items) { continue } // its packages have folders that look like build output
            progress("Looking for build output in \(folder)...")
            for sub in items where sub.kind == .folder {
                if let index = Self.findKind(sub, siblings: items) {
                    guard seen.insert(sub.path).inserted else { continue }
                    let kind = Self.kinds[index]
                    guard let (tally, status) = try Self.examine(sub, kind, siblings: items, git, context) else { continue }
                    var notes = ["Last changed: \(tally.newest.formatted(date: .numeric, time: .omitted))", status == .noRepository ? "Not in a git repository" : "Not tracked by git"]
                    if Self.hasLostPython(sub.path) { notes.append("Broken: its Python is no longer installed") }
                    if let user = context.openFiles.user(of: sub.path) { notes.insert("In use by \(user), will be skipped", at: 0) }
                    groups[groups.firstIndex { $0.id == kind.id }!].entries.append(
                        CleanupEntry(key: sub.path, detail: notes.joined(separator: "   "), bytes: tally.bytes, files: tally.files))
                } else if Self.shouldSearch(sub, context) {
                    pending.append(sub.path)
                }
            }
        }
        return groups
    }

    public func clean(_ groups: [CleanupGroup], _ context: CleanerContext, progress: Progress) -> [String: CleanResult] {
        let git = GitFiles()
        return cleanEntries(groups, progress: progress) { group, entry, result in
            guard let folder = FileItem(entry.key) else { return }
            // Check again: it may have been built or committed since the scan.
            guard let siblings = FileWalker.children((folder.path as NSString).deletingLastPathComponent),
                  let index = Self.findKind(folder, siblings: siblings), Self.kinds[index].id == group.id,
                  (try? Self.examine(folder, Self.kinds[index], siblings: siblings, git, context)) != nil else {
                if !Task.isCancelled { result.fail("\(folder.path): changed since the scan; skipped. Scan again.") }
                return
            }
            if let user = context.openFiles.user(of: folder.path) {
                result.fail("\(folder.path): in use by \(user); skipped")
                return
            }
            FileWalker.delete(folder, &result)
        }
    }

    /// Hidden tool folders, packages, finished releases, app bundles and ~/Library hold no projects of yours.
    private static func shouldSearch(_ folder: FileItem, _ context: CleanerContext) -> Bool {
        !folder.name.hasPrefix(".") && !["node_modules", "site-packages", "dist", "Pods"].contains(folder.name)
            && !FileWalker.matches(folder.name, ["*.app", "*.framework", "*.xcframework", "*.xcodeproj", "*.xcworkspace", "*.photoslibrary"])
            && folder.path != context.home + "/Library"
    }

    /// A virtual environment or a conda environment.
    private static func isPythonEnvironment(_ items: [FileItem]) -> Bool { items.contains { $0.name == "pyvenv.cfg" || $0.name == "conda-meta" } }

    /// true for a virtual environment whose Python is certainly gone, so it can't run any more.
    private static func hasLostPython(_ folder: String) -> Bool {
        guard let config = try? String(contentsOfFile: folder + "/pyvenv.cfg", encoding: .utf8) else { return false }
        for line in config.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts[0] == "home" { return SystemInfo.isProvablyMissing(parts[1]) }
        }
        return false
    }

    /// The kind of build output a folder is, judged by its name, the items next to it and what it holds.
    private static func findKind(_ folder: FileItem, siblings: [FileItem]) -> Int? {
        guard folder.kind == .folder else { return nil }
        let names = (FileWalker.children(folder.path) ?? []).map(\.name)
        guard !names.isEmpty else { return nil }
        return kinds.firstIndex { kind in
            func has(_ patterns: [String]) -> Bool { names.contains { FileWalker.matches($0, patterns) } }
            return FileWalker.matches(folder.name, kind.folders)
                && (kind.strict ? names.allSatisfy { FileWalker.matches($0, kind.contents) } : has(kind.contents))
                && (kind.alsoContents.isEmpty || has(kind.alsoContents))
                && (kind.projects.isEmpty || siblings.contains { FileWalker.matches($0.name, kind.projects) })
        }
    }

    /// Returns nil when the folder must be kept.
    private static func examine(_ folder: FileItem, _ kind: Kind, siblings: [FileItem], _ git: GitFiles, _ context: CleanerContext) throws -> (FileWalker.Tally, GitStatus)? {
        if PathPattern.realPath(Bundle.main.bundlePath).hasPrefix(folder.path + "/") { return nil } // this program
        let status = git.check(folder.path)
        if status == .tracked || status == .unknown { return nil }
        if status == .noRepository, !kind.proofOfProject.isEmpty, !siblings.contains(where: { FileWalker.matches($0.name, kind.proofOfProject) }) { return nil }
        // Swift Package Manager checks out the packages it downloads as repositories, and can do so again.
        if kind.id != "build.swift", try holdsRepository(folder.path) { return nil }
        var tally = FileWalker.Tally()
        try FileWalker.measure(folder, into: &tally)
        return tally.files > 0 && tally.newest <= context.cutoff() ? (tally, status) : nil
    }

    /// A repository inside may have work that exists nowhere else.
    private static func holdsRepository(_ folder: String) throws -> Bool {
        try Task.checkCancellation()
        for item in FileWalker.children(folder) ?? [] {
            if item.name.lowercased() == ".git" { return true }
            if item.kind == .folder, try holdsRepository(item.path) { return true }
        }
        return false
    }
}
