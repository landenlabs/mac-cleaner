// Copyright (c) 2026 LanDen Labs - Dennis Lang
import Foundation

/// Status only: free space, local Time Machine snapshots, and the largest files in the home folder.
public struct StorageModule: CleanerModule {
    private static let largeFile: Int64 = 500_000_000
    private static let maxFiles = 200
    /// macOS asks for permission before an app may read these.
    private static let protected = ["Desktop", "Documents", "Downloads"]

    public init() {}

    public let id = "storage"
    public let title = "Storage"
    public let symbol = "internaldrive"
    public let description = "Free space, local snapshots and your largest files. Nothing is deleted here."
    public let reportOnly = true
    public let fullDiskNote: String? = "large files on the Desktop and in Documents and Downloads"

    public func scan(_ context: CleanerContext, progress: Progress) throws -> [CleanupGroup] {
        var volumes = CleanupGroup(id: "storage.volumes", name: "Disks", category: "Storage",
                                   description: "Size is the space in use. Purgeable space is freed by macOS when it is needed.", infoOnly: true)
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        for url in FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: .skipHiddenVolumes) ?? [] {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), let total = values.volumeTotalCapacity, total > 0 else { continue }
            let free = Int64(values.volumeAvailableCapacity ?? 0)
            let purgeable = max(0, (values.volumeAvailableCapacityForImportantUsage ?? 0) - free)
            volumes.entries.append(CleanupEntry(
                key: url.path, display: "\(values.volumeName ?? url.path) (\(url.path))",
                detail: "\(Format.bytes(free)) free of \(Format.bytes(Int64(total)))" + (purgeable > 0 ? ", plus \(Format.bytes(purgeable)) purgeable" : ""),
                bytes: Int64(total) - free))
        }

        var snapshots = CleanupGroup(id: "storage.snapshots", name: "Local snapshots", category: "Storage",
                                     description: "Snapshots on the startup disk. They keep deleted files, so space may not be freed until macOS removes them. "
                                         + "macOS does that by itself, usually within a day or when space is low.", infoOnly: true)
        if let (_, data) = SystemInfo.run("/usr/bin/tmutil", ["listlocalsnapshots", "/"]) {
            for line in String(decoding: data, as: UTF8.self).split(separator: "\n") where line.hasPrefix("com.apple.") {
                snapshots.entries.append(CleanupEntry(key: String(line), paths: []))
            }
        }

        let note = context.hasFullDiskAccess ? "" : " Without Full Disk Access, \(Self.protected.joined(separator: ", ")) are left out."
        var large = CleanupGroup(id: "storage.large", name: "Large files", category: "Storage",
                                 description: "Files of \(Format.bytes(Self.largeFile)) or more in your home folder, outside Library, hidden folders and photo libraries." + note, infoOnly: true)
        let top = (FileWalker.children(context.home) ?? []).filter { $0.name != "Library" && (context.hasFullDiskAccess || !Self.protected.contains($0.name)) }
        large.entries = try findLarge(in: top, progress: progress).map {
            CleanupEntry(key: $0.path, detail: "Last changed: \($0.modified.formatted(date: .numeric, time: .omitted))", bytes: $0.bytes, files: 1)
        }
        large.entries = Array(large.entries.sorted { $0.bytes > $1.bytes }.prefix(Self.maxFiles))
        return [volumes, snapshots, large]
    }

    public func clean(_ groups: [CleanupGroup], _ context: CleanerContext, progress: Progress) -> [String: CleanResult] { [:] }

    /// A home folder can hold millions of files, so several folders are read at the same time.
    private func findLarge(in top: [FileItem], progress: Progress) throws -> [FileItem] {
        let lock = NSLock()
        var found = [FileItem](), pending = [FileItem]()
        func sort(_ items: [FileItem]) {
            let items = items.filter { !$0.name.hasPrefix(".") && !$0.name.hasSuffix(".photoslibrary") }
            let files = items.filter { $0.kind == .file && $0.bytes >= Self.largeFile }, folders = items.filter { $0.kind == .folder }
            lock.withLock {
                found += files
                pending += folders
            }
        }
        sort(top)
        while !pending.isEmpty {
            try Task.checkCancellation() // the threads below don't know about the task
            progress("Looking for large files in \(pending.last!.path)...")
            let batch = Array(pending.suffix(256))
            pending.removeLast(batch.count)
            DispatchQueue.concurrentPerform(iterations: batch.count) { i in
                sort((FileWalker.children(batch[i].path) ?? []).filter { $0.device == batch[i].device })
            }
        }
        return found
    }
}

public enum Format {
    public static func bytes(_ value: Int64) -> String { value.formatted(.byteCount(style: .file)) }
}
