import Foundation
import SQLite3

/// Isolate SQLite access from the UI. Extraction suspends between files so
/// the first searchable documents are available during a long initial scan.
public actor ContentIndex {
    private var db: OpaquePointer?
    private struct Record {
        let row: Int64
        let modified: Date?
        let size: Int?
        let bytes: Int
    }
    private var records: [String: Record] = [:]
    private var total = 0
    private var count = 0
    private var serial: Int64 = 0
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private let speech: Bool

    public init(speech: Bool = false) {
        self.speech = speech
        var db: OpaquePointer?
        if sqlite3_open(":memory:", &db) != SQLITE_OK ||
            sqlite3_exec(db, "PRAGMA temp_store=MEMORY; CREATE VIRTUAL TABLE docs USING fts5(path UNINDEXED, body, tokenize='unicode61 remove_diacritics 2')", nil,nil,nil) != SQLITE_OK {
            sqlite3_close(db)
            db = nil
        }
        self.db = db
    }
    deinit { sqlite3_close(db) }

    public func rebuild(_ files: [Entry], progress: @Sendable (Int, Bool) async -> Void) async {
        guard let db else { await progress(0, true); return }
        var fast = [Entry]()
        var slow = [Entry]()
        for file in files where file.kind == .file {
            guard let ext = file.url?.pathExtension.lowercased(), Extract.supported.contains(ext) else { continue }
            if Extract.images.contains(ext) || Extract.media.contains(ext) { slow.append(file) }
            else { fast.append(file) }
        }
        func newer(_ a: Entry, _ b: Entry) -> Bool { (a.modified ?? .distantPast) > (b.modified ?? .distantPast) }
        let candidates = fast.sorted(by: newer) + slow.sorted(by: newer)
        let current = Dictionary(candidates.map { ($0.id, $0) }, uniquingKeysWith: { a,_ in a })
        for (path, old) in records {
            if Task.isCancelled { return }
            if let item = current[path], item.modified == old.modified && item.size == old.size { continue }
            if old.bytes > 0 {
                sqlite3_exec(db, "DELETE FROM docs WHERE rowid=\(old.row)", nil,nil,nil)
                total -= old.bytes
                count -= 1
            }
            records[path] = nil
        }
        var limited = false
        var last = Date()
        await progress(count, false)
        for item in candidates {
            guard !Task.isCancelled else { return }
            guard let url = item.url, records[item.id] == nil else { continue }
            if total >= 64 * 1024 * 1024 { limited = true; break }
            let raw = await Extract.read(url, speech: speech)
            guard !Task.isCancelled else { return }
            let text = String(decoding: raw.utf8.prefix(Extract.limit), as: UTF8.self)
                .split(whereSeparator: { $0.isWhitespace || $0 == "\0" }).joined(separator: " ")
            serial += 1
            if !text.isEmpty {
                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(db, "INSERT INTO docs(rowid,path,body) VALUES(?,?,?)", -1, &stmt, nil) == SQLITE_OK else {
                    limited = true; continue
                }
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_int64(stmt, 1, serial)
                sqlite3_bind_text(stmt, 2, item.id, -1, transient)
                sqlite3_bind_text(stmt, 3, text, -1, transient)
                guard sqlite3_step(stmt) == SQLITE_DONE else { limited = true; continue }
                total += text.utf8.count
                count += 1
            }
            records[item.id] = Record(row: serial, modified: item.modified, size: item.size, bytes: text.utf8.count)
            if Date().timeIntervalSince(last) >= 1 {
                last = Date()
                await progress(count, false)
            }
        }
        await progress(count, limited)
    }

    public func hits(_ query: String) -> [String: String] {
        let tokens = query.split { !$0.isLetter && !$0.isNumber }
        guard let db, !tokens.isEmpty, tokens.count <= 32, query.utf8.count < 1024 else { return [:] }
        let match = tokens.map { "\"" + $0 + "\"*" }.joined(separator: " AND ")
        var stmt: OpaquePointer?
        let sql = "SELECT path, snippet(docs,1,'','','…',16) FROM docs WHERE docs MATCH ? ORDER BY rank LIMIT 200"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [:] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, match, -1, transient)
        var result = [String: String]()
        while !Task.isCancelled && sqlite3_step(stmt) == SQLITE_ROW {
            let path = String(cString: sqlite3_column_text(stmt, 0))
            let snippet = String(cString: sqlite3_column_text(stmt, 1))
            result[path] = String(snippet.prefix(240))
        }
        return result
    }
}
