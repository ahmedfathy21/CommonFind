import Foundation
import CoreServices
import SQLite3

public struct CatalogSnapshot: Sendable {
    public let entries: [Entry]
    public let recent: [Entry]
    public let cursors: [URL: UInt64]
    public let skipped: Int
}

extension ContentIndex {
    static func prefix(_ root: String) -> String { root == "/" ? "/" : root + "/" }
    func isUserPath(_ path: String) -> Bool {
        userRoots.contains { path.hasPrefix(Self.prefix($0)) }
    }

    // Foundation sometimes shortens /private/var to /var, whereas the
    // directory enumerator and FSEvents return physical paths.
    public nonisolated static func physical(_ url: URL) -> URL {
        guard let path = realpath(url.path, nil) else { return url }
        defer { free(path) }
        return URL(fileURLWithPath: String(cString: path), isDirectory: true)
    }

    private static func identity(_ root: URL) -> String {
        guard FileManager.default.isReadableFile(atPath: root.path),
              let attrs = try? FileManager.default.attributesOfItem(atPath: root.path),
              let device = attrs[.systemNumber], let inode = attrs[.systemFileNumber] else { return "" }
        let volume = (try? root.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString) ?? String(describing: device)
        return "\(volume):\(inode)"
    }

    private func readEntries(_ suffix: String = "") throws -> [Entry] {
        var result = [Entry]()
        try db?.run("SELECT path,kind,modified,size FROM files" + suffix) { stmt in
            guard let kind = Entry.Kind(rawValue: string(stmt,1)) else { return }
            let date = sqlite3_column_type(stmt,2) == SQLITE_NULL ? nil : Date(timeIntervalSinceReferenceDate: sqlite3_column_double(stmt,2))
            let size = sqlite3_column_type(stmt,3) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(stmt,3))
            let url = URL(fileURLWithPath: string(stmt,0), isDirectory: kind == .folder || kind == .app)
            result.append(Entry(url: url, kind: kind, modified: date, size: size))
        }
        return result
    }

    private static func before(_ a: Entry, _ b: Entry) -> Bool {
        let cmp = a.name.localizedStandardCompare(b.name)
        return cmp == .orderedSame ? a.id < b.id : cmp == .orderedAscending
    }

    func replace(_ files: [Entry], under root: String?) throws {
        let old = entries.filter { item in root.map { item.id.hasPrefix(Self.prefix($0)) } ?? true }
        let byPath = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a,_ in a })
        let paths = Set(files.map(\.id))
        for item in old where !paths.contains(item.id) { try remove(item.id) }
        for file in files {
            if let previous = byPath[file.id] {
                if previous.modified == file.modified && previous.size == file.size && previous.kind == file.kind { continue }
                try remove(file.id, replacingWith: file.kind)
            }
            try insert(file)
        }
    }

    private func snapshot(_ cursors: [URL: UInt64] = [:], skipped: Int) throws -> CatalogSnapshot {
        let recent = try readEntries(" WHERE personal=1 ORDER BY modified DESC LIMIT 12")
        return CatalogSnapshot(entries: entries, recent: recent, cursors: cursors, skipped: skipped)
    }

    /// Capture the event watermark BEFORE scanning. A change during the scan
    /// is replayed on watcher startup, even if the process exits first.
    public func start(apps: [URL], folders: [URL], contents: Bool, speech: Bool,
                      force: Bool = false) throws -> CatalogSnapshot {
        let db = try connect()
        let roots = Set((apps + folders).map { Self.physical($0) })
        userRoots = Set(folders.map { Self.physical($0).path })
        let now = FSEventsGetCurrentEventId()
        var saved = [String: (String, UInt64)]()
        try db.run("SELECT path,identity,cursor FROM roots") {
            saved[string($0,0)] = (string($0,1), UInt64(bitPattern: sqlite3_column_int64($0,2)))
        }
        var skipped = 0
        var cursors = [URL: UInt64]()
        let current = Set(roots.map(\.path))
        entries = try readEntries().sorted(by: Self.before)
        try recount()
        if Set(saved.keys) != current {
            // Keep files covered by another root when one of two overlapping
            // folders is removed. Never re-extract unchanged sibling folders.
            let removed = Set(saved.keys).subtracting(current)
            let orphaned = Set(entries.lazy.map(\.id).filter { path in
                !current.contains { path.hasPrefix(Self.prefix($0)) }
            })
            try db.transaction {
                for path in orphaned { try remove(path) }
                for root in removed { try db.run("DELETE FROM roots WHERE path=?", [root]) }
                if !orphaned.isEmpty { try db.exec("INSERT INTO docs(docs) VALUES('optimize')") }
            }
            entries.removeAll { orphaned.contains($0.id) }
        }
        try configure(contents: contents, speech: speech)
        for root in roots {
            try Task.checkCancellation()
            let id = Self.identity(root)
            if !force, !id.isEmpty, let (old,cursor) = saved[root.path],
               old == id, cursor > 0, cursor <= now {
                cursors[root] = cursor
                continue
            }
            let scan = try rescan(root, cursor: now)
            skipped += scan.skipped
            cursors[root] = now
        }
        return try snapshot(cursors, skipped: skipped)
    }

    private func rescan(_ root: URL, cursor: UInt64) throws -> Scan {
        let scan = Scan.read([root], homeRoot: homeNamesOnly ? root.path : nil)
        try Task.checkCancellation()
        scans += 1
        let identity = scan.skipped == 0 ? Self.identity(root) : ""
        try db?.transaction {
            try replace(scan.entries, under: root.path)
            try db?.run("INSERT OR REPLACE INTO roots VALUES(?,?,?)", [root.path,identity,Int64(bitPattern: cursor)])
        }
        let prefix = Self.prefix(root.path)
        entries.removeAll { $0.id.hasPrefix(prefix) }
        entries += scan.entries
        entries.sort(by: Self.before)
        return scan
    }

    public func apply(_ batch: Changes, root: URL) throws -> CatalogSnapshot {
        let db = try connect()
        let prefix = Self.prefix(root.path)
        if batch.rescan || batch.paths.contains(root.path) || batch.paths.contains(where: { !$0.hasPrefix(prefix) }) {
            let scan = try rescan(root, cursor: FSEventsGetCurrentEventId())
            return try snapshot(skipped: scan.skipped)
        }
        var removePaths = Set<String>()
        var additions = [String: Entry]()
        var skipped = 0
        var covered = [String]()
        for path in batch.paths.sorted() {
            try Task.checkCancellation()
            guard !covered.contains(where: { path.hasPrefix($0) }) else { continue }
            if homeNamesOnly && Scan.excludedFromHome(path, root: root.path) { continue }
            let relative = path.dropFirst(prefix.count)
            guard !relative.split(separator: "/").contains(where: { $0.hasPrefix(".") }) else { continue }
            let url = URL(fileURLWithPath: path, isDirectory: false)
            let parent = url.deletingLastPathComponent().path
            if parent != root.path {
                var folder = false
                try db.run("SELECT kind FROM files WHERE path=?", [parent]) { folder = string($0,0) == Entry.Kind.folder.rawValue }
                if !folder { continue } // package, symlink, or hidden ancestor
            }
            var oldKind: String?
            try db.run("SELECT kind FROM files WHERE path=?", [path]) { oldKind = string($0,0) }
            let item = Scan.inspect(url)
            if oldKind == Entry.Kind.folder.rawValue && item?.kind == .folder { continue }
            if oldKind != nil { removePaths.insert(path) }
            if oldKind == Entry.Kind.folder.rawValue {
                let childPrefix = Self.prefix(path)
                removePaths.formUnion(entries.lazy.map(\.id).filter { $0.hasPrefix(childPrefix) })
            }
            if let item {
                additions[path] = item
                if item.kind == .folder {
                    let scan = Scan.read([url], homeRoot: homeNamesOnly ? root.path : nil)
                    skipped += scan.skipped
                    for child in scan.entries { additions[child.id] = child }
                    covered.append(Self.prefix(path))
                }
            }
        }
        try Task.checkCancellation()
        try db.transaction {
            for path in removePaths { try remove(path, replacingWith: additions[path]?.kind) }
            for file in additions.values { try insert(file) }
            if batch.cursor > 0 {
                try db.run("UPDATE roots SET cursor=max(cursor,?) WHERE path=?", [Int64(bitPattern: batch.cursor),root.path])
            }
        }
        if !removePaths.isEmpty { entries.removeAll { removePaths.contains($0.id) } }
        if additions.count > 32 {
            entries += additions.values
            entries.sort(by: Self.before)
        } else {
            for file in additions.values {
                var low = 0, high = entries.count
                while low < high {
                    let mid = (low + high) / 2
                    if Self.before(entries[mid], file) { low = mid + 1 } else { high = mid }
                }
                entries.insert(file, at: low)
            }
        }
        return try snapshot(skipped: skipped)
    }
}
