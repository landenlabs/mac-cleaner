// Copyright (c) 2026 LanDen Labs - Dennis Lang
import Foundation

public enum ItemKind: Sendable { case file, folder, link, other }

/// What lstat() says about a path. Links are described, never followed.
public struct FileItem: Sendable {
    public let path: String
    public let name: String
    public let kind: ItemKind
    /// Space used on disk. Sparse files and files that are only in the cloud count for what they really use.
    public let bytes: Int64
    /// The latest of the modified, created and status-changed times. Unpacking an archive can set the first two
    /// to old dates, but never the third.
    public let newest: Date
    public let modified: Date
    public let owner: uid_t
    public let device: dev_t

    public init?(_ path: String) {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        self.init(path: path, name: (path as NSString).lastPathComponent, st)
    }

    fileprivate init(path: String, name: String, _ st: stat) {
        self.path = path
        self.name = name
        switch st.st_mode & S_IFMT {
        case S_IFREG: kind = .file
        case S_IFDIR: kind = .folder
        case S_IFLNK: kind = .link
        default: kind = .other
        }
        bytes = Int64(st.st_blocks) * 512
        func date(_ t: timespec) -> Date { Date(timeIntervalSince1970: Double(t.tv_sec) + Double(t.tv_nsec) / 1e9) }
        modified = date(st.st_mtimespec)
        newest = max(modified, date(st.st_birthtimespec), date(st.st_ctimespec))
        owner = st.st_uid
        device = st.st_dev
    }
}

/// Measures and deletes files in a folder tree. Never follows symbolic links and never enters another volume,
/// so a link or a mounted disk inside a cache can't send a delete into an unrelated place.
public enum FileWalker {
    /// The items directly in a folder, or nil when it can't be read.
    public static func children(_ path: String) -> [FileItem]? {
        guard let folder = opendir(path) else { return nil }
        defer { closedir(folder) }
        let descriptor = dirfd(folder)
        var items = [FileItem]()
        while let entry = readdir(folder) {
            // Asking relative to the open folder is much faster than looking up each full path.
            let name = withUnsafePointer(to: &entry.pointee.d_name) { tuple in
                tuple.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(cString: $0) }
            }
            var st = stat()
            if name == "." || name == ".." || fstatat(descriptor, name, &st, AT_SYMLINK_NOFOLLOW) != 0 { continue }
            items.append(FileItem(path: path + "/" + name, name: name, st))
        }
        return items
    }

    public static func folders(_ path: String) -> [FileItem] { (children(path) ?? []).filter { $0.kind == .folder } }

    public static func exists(_ path: String) -> Bool { FileItem(path) != nil }

    public static func matches(_ name: String, _ pattern: String) -> Bool { fnmatch(pattern, name, FNM_CASEFOLD) == 0 }

    public static func matches(_ name: String, _ patterns: [String]) -> Bool { patterns.contains { matches(name, $0) } }

    public struct Tally: Sendable {
        public var bytes: Int64 = 0
        public var files = 0
        public var newest = Date.distantPast
        /// Something was left out: a folder that can't be read, or an item that is too new or of a kind that is never deleted.
        public var skipped = false
        public init() {}
    }

    /// Adds up the files in a tree that match the pattern and are old enough. Links count as files without a size.
    public static func measure(_ item: FileItem, pattern: String = "*", cutoff: Date = .distantFuture, into tally: inout Tally) throws {
        try Task.checkCancellation()
        switch item.kind {
        case .file, .link:
            guard matches(item.name, pattern), item.newest <= cutoff else { tally.skipped = true; return }
            tally.files += 1
            tally.bytes += item.bytes
            tally.newest = max(tally.newest, item.newest)
        case .folder:
            guard let items = children(item.path) else { tally.skipped = true; return }
            for child in items {
                if child.device == item.device { try measure(child, pattern: pattern, cutoff: cutoff, into: &tally) } else { tally.skipped = true }
            }
        case .other:
            tally.skipped = true
        }
    }

    /// Deletes one file, or a link itself.
    @discardableResult
    public static func deleteFile(_ item: FileItem, _ result: inout CleanResult) -> Bool {
        guard item.kind == .file || item.kind == .link else { return false }
        if unlink(item.path) == 0 {
            result.bytesFreed += item.bytes
            result.itemsRemoved += 1
            return true
        }
        if errno == ENOENT { return true } // already gone
        result.fail("\(item.path): \(String(cString: strerror(errno)))")
        return false
    }

    /// Deletes the matching, old-enough files in a tree, then the folders that end up empty.
    /// The top folder goes only when `removeSelf` is true.
    public static func deleteTree(_ folder: FileItem, pattern: String = "*", cutoff: Date = .distantFuture, removeSelf: Bool, _ result: inout CleanResult) {
        guard !Task.isCancelled, folder.kind == .folder else { return }
        guard let items = children(folder.path) else {
            result.fail("\(folder.path): can't be read")
            return
        }
        for item in items where item.device == folder.device {
            if Task.isCancelled { return }
            switch item.kind {
            case .folder: deleteTree(item, pattern: pattern, cutoff: cutoff, removeSelf: true, &result)
            case .file, .link: if matches(item.name, pattern), item.newest <= cutoff { deleteFile(item, &result) }
            case .other: break // sockets and pipes belong to running programs
            }
        }
        // `folder` was read before its files were deleted, so its dates are still the old ones.
        // rmdir() fails, harmlessly, on a folder that isn't empty.
        if removeSelf, folder.newest <= cutoff { rmdir(folder.path) }
    }

    /// Deletes a file or a tree. Counts a removed empty folder as one item.
    public static func delete(_ item: FileItem, pattern: String = "*", cutoff: Date = .distantFuture, _ result: inout CleanResult) {
        guard item.kind == .folder else {
            if matches(item.name, pattern), item.newest <= cutoff { deleteFile(item, &result) }
            return
        }
        let before = result.itemsRemoved
        deleteTree(item, pattern: pattern, cutoff: cutoff, removeSelf: true, &result)
        if result.itemsRemoved == before, !exists(item.path) { result.itemsRemoved += 1 }
    }
}

/// Expands folder patterns like `~/Library/Caches/Google/Chrome/*/Cache`. `~` is the home folder, `$TMPDIR` the
/// user's temp folder, and `*` / `?` may be used in any folder name. Only real folders that exist are returned.
public enum PathPattern {
    public static func resolve(_ path: String, home: String, temp: String = NSTemporaryDirectory()) -> String {
        if path == "~" || path.hasPrefix("~/") { return home + path.dropFirst() }
        if path.hasPrefix("$TMPDIR") { return (temp.hasSuffix("/") ? String(temp.dropLast()) : temp) + path.dropFirst(7) }
        return path
    }

    public static func expand(_ pattern: String, home: String, temp: String) -> [String] {
        var current = [""]
        for part in resolve(pattern, home: home, temp: temp).split(separator: "/").map(String.init) {
            if part.contains(where: { "*?[".contains($0) }) {
                current = current.flatMap { base in
                    FileWalker.folders(base.isEmpty ? "/" : base).filter { FileWalker.matches($0.name, part) }.map(\.path)
                }
            } else {
                current = current.map { $0 + "/" + part }
            }
        }
        var seen = Set<String>()
        return current.filter { FileItem($0)?.kind == .folder }.map(realPath).filter { seen.insert($0).inserted }
    }

    /// The path without links, such as /private/var for /var. lsof reports paths this way.
    public static func realPath(_ path: String) -> String {
        guard let real = realpath(path, nil) else { return path }
        defer { free(real) }
        return String(cString: real)
    }
}
