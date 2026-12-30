// Copyright (c) 2026 LanDen Labs - Dennis Lang
import AppKit
import Foundation

public enum SystemInfo {
    public static var dataDirectory: String { NSHomeDirectory() + "/Library/Application Support/MacCleaner" }
    public static var backupDirectory: String { dataDirectory + "/backups" }

    /// macOS has no question to ask, so try to open a file that only programs with Full Disk Access can read.
    public static func hasFullDiskAccess() -> Bool {
        let fd = open(NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY)
        guard fd >= 0 else { return false }
        close(fd)
        return true
    }

    /// Runs a program and returns its output, or nil when it can't be started or takes too long.
    public static func run(_ program: String, _ arguments: [String], timeout: TimeInterval = 30) -> (status: Int32, output: Data)? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(["LC_ALL": "en_US.UTF-8"]) { $1 }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let timer = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timer.cancel()
        return process.terminationReason == .exit ? (process.terminationStatus, output) : nil
    }

    /// true only when a path is certainly gone: not when it can't be read or is on a disk that isn't connected.
    public static func isProvablyMissing(_ path: String) -> Bool {
        guard path.hasPrefix("/") else { return false }
        var st = stat()
        if stat(path, &st) == 0 || (errno != ENOENT && errno != ENOTDIR) { return false }
        let parts = path.split(separator: "/")
        if parts.first == "Volumes", parts.count > 1, !FileWalker.exists("/Volumes/" + parts[1]) { return false }
        return true
    }
}

/// Which files are open, and by which program. Unlike Windows, macOS lets you delete a file that is in use,
/// which can break the program that uses it, so cleaning asks first. Reads the list once, on first use.
public final class OpenFiles: @unchecked Sendable {
    private let lock = NSLock()
    private let read: @Sendable () -> [String: String]?
    private var loaded = false
    private var programs = [String: String]()
    private var sorted: [String]?

    /// - Parameter read: returns path → program name, or nil when the list can't be read. Tests pass their own.
    public init(read: @escaping @Sendable () -> [String: String]? = OpenFiles.lsof) { self.read = read }

    private func paths() -> [String]? {
        lock.lock()
        defer { lock.unlock() }
        if !loaded {
            loaded = true
            if let list = read() {
                programs = list
                sorted = list.keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
            }
        }
        return sorted
    }

    /// false when the list couldn't be read. Then nothing should be deleted.
    public var isKnown: Bool { paths() != nil }

    /// The program that has this file, or anything in this folder, open. nil when none does.
    public func user(of path: String) -> String? {
        guard let paths = paths() else { return "an unknown program (open files can't be listed)" }
        if let program = programs[path] { return program }
        let prefix = path + "/"
        var low = 0, high = paths.count
        while low < high {
            let middle = (low + high) / 2
            if paths[middle].utf8.lexicographicallyPrecedes(prefix.utf8) { low = middle + 1 } else { high = middle }
        }
        return low < paths.count && paths[low].hasPrefix(prefix) ? programs[paths[low]] : nil
    }

    /// Open files of all processes this user may look at.
    @Sendable public static func lsof() -> [String: String]? {
        // lsof ends with an error status when it couldn't look at everything, so judge it by its output.
        guard let (_, data) = SystemInfo.run("/usr/sbin/lsof", ["-nPw", "+c", "0", "-F", "cn"], timeout: 60) else { return nil }
        var result = [String: String]()
        var program = ""
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            if line.first == "c" {
                program = line.dropFirst().replacingOccurrences(of: "\\x20", with: " ")
            } else if line.first == "n", program != ProcessInfo.processInfo.processName, line.dropFirst().first == "/" {
                var path = String(line.dropFirst())
                if path.hasPrefix("/System/Volumes/Data/") { path.removeFirst("/System/Volumes/Data".count) }
                result[path] = program
            }
        }
        return result.isEmpty ? nil : result
    }
}

public enum RunningApps {
    /// Names of the running apps whose bundle id matches one of the patterns, such as "com.jetbrains.*".
    public static func find(_ patterns: [String]) -> [String] {
        let names = NSWorkspace.shared.runningApplications
            .filter { app in app.bundleIdentifier.map { FileWalker.matches($0, patterns) } ?? false }
            .compactMap(\.localizedName)
        return Array(Set(names)).sorted()
    }

    public static let ides = ["com.google.android.studio*", "com.jetbrains.intellij*", "com.jetbrains.pycharm*", "com.jetbrains.WebStorm*",
                              "com.jetbrains.CLion*", "com.jetbrains.rider*", "com.jetbrains.goland*", "com.jetbrains.AppCode*",
                              "com.jetbrains.PhpStorm*", "com.jetbrains.rubymine*", "com.jetbrains.datagrip*", "com.jetbrains.rustrover*"]
}

public enum GitStatus: Sendable {
    case noRepository
    /// In a repository, and nothing in the folder is committed or staged.
    case untracked
    case tracked
    /// In a repository, but git is missing or failed.
    case unknown
}

/// Tells whether folders hold files that are under version control. Reads each repository once.
public final class GitFiles {
    /// For each repository: every tracked file and every folder with one below it, or nil when git failed.
    private var repositories = [String: Set<String>?]()

    public init() {}

    public func check(_ path: String) -> GitStatus {
        var repository = (path as NSString).deletingLastPathComponent
        while !FileWalker.exists(repository + "/.git") { // .git may be a file
            if repository == "/" || repository.isEmpty { return .noRepository }
            repository = (repository as NSString).deletingLastPathComponent
        }
        if repositories[repository] == nil { repositories.updateValue(Self.readTracked(repository), forKey: repository) }
        guard let tracked = repositories[repository] ?? nil else { return .unknown }
        return tracked.contains(Self.normalize(String(path.dropFirst(repository.count + 1)))) ? .tracked : .untracked
    }

    /// Mac disks ignore case and Unicode form by default. A wrong match only keeps a folder.
    private static func normalize(_ path: String) -> String { path.precomposedStringWithCanonicalMapping.lowercased() }

    private static func readTracked(_ repository: String) -> Set<String>? {
        // fsmonitor could start a program named in the repository's own settings.
        guard let (status, data) = SystemInfo.run("/usr/bin/git", ["-c", "core.fsmonitor=false", "-C", repository, "ls-files", "-z"]),
              status == 0 else { return nil }
        var result = Set<String>()
        for file in data.split(separator: 0) {
            // A submodule is listed by its folder name, so the path itself counts too.
            var path = Substring(normalize(String(decoding: file, as: UTF8.self)))
            while !path.isEmpty, result.insert(String(path)).inserted {
                path = path.lastIndex(of: "/").map { path[..<$0] } ?? ""
            }
        }
        return result
    }
}
