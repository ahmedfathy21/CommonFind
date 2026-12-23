import Foundation
import SQLite3

// Owned exclusively by ContentIndex. Every write affecting a checkpoint and
// its corresponding catalog entries commits in the same SQLite transaction.
final class Database {
    private let handle: OpaquePointer
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private var statements: [String: OpaquePointer] = [:]
    struct Failure: Error { let message: String }

    init(_ url: URL?) throws {
        var connection: OpaquePointer?
        if let url {
            let folder = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        }
        guard sqlite3_open(url?.path ?? ":memory:", &connection) == SQLITE_OK, let connection else {
            sqlite3_close(connection)
            throw Failure(message: "Cannot open search database")
        }
        handle = connection
        if let url {
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
        sqlite3_busy_timeout(handle, 3000)
        try exec("""
            PRAGMA secure_delete=ON;
            PRAGMA temp_store=MEMORY;
            CREATE TABLE IF NOT EXISTS files(
              id INTEGER PRIMARY KEY AUTOINCREMENT, path TEXT UNIQUE NOT NULL, kind TEXT NOT NULL,
              modified REAL, size INTEGER, personal INTEGER NOT NULL, pending INTEGER NOT NULL, bytes INTEGER DEFAULT 0);
            CREATE INDEX IF NOT EXISTS recent ON files(modified DESC) WHERE personal=1;
            CREATE INDEX IF NOT EXISTS todo ON files(pending,modified DESC) WHERE pending>0;
            CREATE VIRTUAL TABLE IF NOT EXISTS docs USING fts5(path UNINDEXED, body, tokenize='unicode61 remove_diacritics 2');
            CREATE TRIGGER IF NOT EXISTS remove_text AFTER DELETE ON files WHEN OLD.bytes>0 BEGIN
              DELETE FROM docs WHERE rowid=OLD.id;
            END;
            CREATE TABLE IF NOT EXISTS roots(path TEXT PRIMARY KEY, identity TEXT, cursor INTEGER);
            CREATE TABLE IF NOT EXISTS usage(path TEXT PRIMARY KEY, weight REAL NOT NULL, last REAL NOT NULL);
            CREATE TABLE IF NOT EXISTS options(key TEXT PRIMARY KEY, value TEXT);
            """)
    }

    deinit {
        for stmt in statements.values { sqlite3_finalize(stmt) }
        sqlite3_close(handle)
    }

    private var failure: Failure { Failure(message: String(cString: sqlite3_errmsg(handle))) }

    func exec(_ sql: String) throws {
        if sqlite3_exec(handle, sql, nil, nil, nil) != SQLITE_OK { throw failure }
    }

    func transaction(_ work: () throws -> Void) throws {
        try exec("BEGIN IMMEDIATE")
        do { try work(); try exec("COMMIT") }
        catch { try? exec("ROLLBACK"); throw error }
    }

    func run(_ sql: String, _ args: [Any?] = [], row: (OpaquePointer) -> Void = { _ in }) throws {
        if statements[sql] == nil {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else { throw failure }
            statements[sql] = stmt
        }
        guard let stmt = statements[sql] else { throw failure }
        defer { sqlite3_reset(stmt); sqlite3_clear_bindings(stmt) }
        for (i, arg) in args.enumerated() {
            let index = Int32(i+1)
            let status: Int32
            switch arg {
            case let number as Int: status = sqlite3_bind_int64(stmt, index, Int64(number))
            case let number as Int64: status = sqlite3_bind_int64(stmt, index, number)
            case let number as Double: status = sqlite3_bind_double(stmt, index, number)
            case let string as String: status = sqlite3_bind_text(stmt, index, string, -1, transient)
            case nil: status = sqlite3_bind_null(stmt, index)
            default: throw Failure(message: "Unexpected parameter type")
            }
            guard status == SQLITE_OK else { throw failure }
        }
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW: row(stmt)
            case SQLITE_DONE: return
            default: throw failure
            }
        }
    }
}

func string(_ stmt: OpaquePointer, _ column: Int32) -> String {
    guard let text = sqlite3_column_text(stmt, column) else { return "" }
    return String(cString: text)
}
