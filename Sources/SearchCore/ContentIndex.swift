import Foundation
import SQLite3

/// The catalog and FTS index share one writer. Pending extraction jobs are
/// durable, so quitting midway through OCR leaves only unfinished work.
public actor ContentIndex {
    let databaseURL: URL?
    let homeNamesOnly: Bool
    var db: Database?
    var speech: Bool
    var enabled = true
    var userRoots = Set<String>()
    var entries = [Entry]()
    var total = 0
    var count = 0
    public private(set) var extractions = 0
    public internal(set) var scans = 0

    public init(speech: Bool = false, databaseURL: URL? = nil, homeNamesOnly: Bool = false) {
        self.homeNamesOnly = homeNamesOnly
        self.speech = speech
        self.databaseURL = databaseURL
    }

    func connect() throws -> Database {
        if let db { return db }
        let connection = try Database(databaseURL)
        db = connection
        return connection
    }

    func recount() throws {
        try db?.run("SELECT count(*),coalesce(sum(bytes),0) FROM files WHERE bytes>0") {
            count = Int(sqlite3_column_int64($0,0))
            total = Int(sqlite3_column_int64($0,1))
        }
    }

    func priority(_ file: Entry) -> Int {
        guard enabled, file.kind == .file, let ext = file.url?.pathExtension.lowercased(),
              Extract.supported.contains(ext), isUserPath(file.id) else { return 0 }
        return Extract.images.contains(ext) || Extract.media.contains(ext) ? 2 : 1
    }

    func insert(_ file: Entry) throws {
        try db?.run("INSERT INTO files(path,kind,modified,size,personal,pending) VALUES(?,?,?,?,?,?)",
                    [file.id, file.kind.rawValue, file.modified?.timeIntervalSinceReferenceDate, file.size, file.kind == .file && isUserPath(file.id) ? 1 : 0, priority(file)])
    }

    func remove(_ path: String, replacingWith kind: Entry.Kind? = nil) throws {
        var keepUsage = false
        try db?.run("SELECT bytes,kind FROM files WHERE path=?", [path]) {
            keepUsage = kind?.rawValue == string($0,1)
            let bytes = Int(sqlite3_column_int64($0,0))
            if bytes > 0 { total -= bytes; count -= 1 }
        }
        if !keepUsage { try db?.run("DELETE FROM usage WHERE path=?", [path]) }
        try db?.run("DELETE FROM files WHERE path=?", [path])
    }

    public func configure(contents: Bool, speech: Bool) throws {
        let db = try connect()
        let mode = contents ? (speech ? "speech" : "text") : "off"
        var old = ""
        try db.run("SELECT value FROM options WHERE key='mode'") { old = string($0,0) }
        self.speech = speech
        enabled = contents
        if old != mode {
            try db.transaction {
                try db.exec("DELETE FROM docs; INSERT INTO docs(docs) VALUES('rebuild'); UPDATE files SET bytes=0,pending=0;")
                if contents {
                    for item in entries where priority(item) > 0 {
                        try db.run("UPDATE files SET pending=? WHERE path=?", [priority(item), item.id])
                    }
                }
                try db.run("INSERT OR REPLACE INTO options VALUES('mode',?)", [mode])
            }
            total = 0
            count = 0
        }
    }

    // For callers supplying a complete, explicit collection.
    public func rebuild(_ files: [Entry], progress: @Sendable (Int, Bool) async -> Void) async {
        do {
            let db = try connect()
            userRoots = ["/"]
            try db.transaction { try replace(files, under: nil) }
            entries = files
            await extractPending(progress: progress)
        } catch { await progress(count, true) }
    }

    public func extractPending(progress: @Sendable (Int, Bool) async -> Void) async {
        guard let db else { await progress(0, true); return }
        var last = Date()
        await progress(count, false)
        do {
            while enabled && !Task.isCancelled {
                var next: (Int64, String)?
                try db.run("SELECT id,path FROM files WHERE pending>0 ORDER BY pending,modified DESC LIMIT 1") {
                    next = (sqlite3_column_int64($0,0),string($0,1))
                }
                guard let (id,path) = next else { break }
                if total >= 64 * 1024 * 1024 { await progress(count, true); return }
                extractions += 1
                let raw = await Extract.read(URL(fileURLWithPath: path, isDirectory: false), speech: speech)
                guard !Task.isCancelled, enabled else { return }
                // A newer event may have removed or replaced this row during extraction.
                var valid = false
                try db.run("SELECT 1 FROM files WHERE id=? AND pending>0", [id]) { _ in valid = true }
                guard valid else { continue }
                let text = String(decoding: raw.utf8.prefix(Extract.limit), as: UTF8.self)
                    .split(whereSeparator: { $0.isWhitespace || $0 == "\0" }).joined(separator: " ")
                try db.transaction {
                    if !text.isEmpty {
                        try db.run("INSERT INTO docs(rowid,path,body) VALUES(?,?,?)", [id,path,text])
                    }
                    try db.run("UPDATE files SET pending=0,bytes=? WHERE id=?", [text.utf8.count,id])
                }
                if !text.isEmpty { total += text.utf8.count; count += 1 }
                if Date().timeIntervalSince(last) >= 1 {
                    last = Date()
                    await progress(count, false)
                }
                await Task.yield()
            }
            if !Task.isCancelled { await progress(count, false) }
        } catch { await progress(count, true) }
    }

    public func hits(_ query: String) -> [String: String] {
        let tokens = query.split { !$0.isLetter && !$0.isNumber }
        guard enabled, let db, !tokens.isEmpty, tokens.count <= 32, query.utf8.count < 1024 else { return [:] }
        let match = tokens.map { "\"" + $0 + "\"*" }.joined(separator: " AND ")
        let sql = "SELECT path, snippet(docs,1,'','','…',16) FROM docs WHERE docs MATCH ? ORDER BY rank LIMIT 200"
        var result = [String: String]()
        try? db.run(sql, [match]) { stmt in
            result[string(stmt,0)] = String(string(stmt,1).prefix(240))
        }
        return result
    }
}
