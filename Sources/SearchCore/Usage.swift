import Foundation
import SQLite3

extension ContentIndex {
    // One aggregate per indexed path. Older launches contribute half as
    // much every two weeks, with no event log or stored query strings.
    private static func decayed(_ row: OpaquePointer, now: Double) -> Double {
        let elapsed = max(0, now - sqlite3_column_double(row, 1))
        return sqlite3_column_double(row, 0) * exp2(-elapsed / (14 * 86400))
    }

    public func recordOpen(_ item: Entry, at date: Date = Date()) throws {
        guard item.kind == .app || item.kind == .file else { return }
        let db = try connect()
        let now = date.timeIntervalSinceReferenceDate
        try db.transaction {
            var weight = 1.0
            try db.run("SELECT weight,last FROM usage WHERE path=?", [item.id]) {
                weight += Self.decayed($0, now: now)
            }
            // An asynchronous launch may complete after a folder was removed.
            try db.run("""
                INSERT OR REPLACE INTO usage(path,weight,last)
                SELECT path,?,? FROM files WHERE path=? AND kind=?
                """, [weight, now, item.id, item.kind.rawValue])
        }
    }

    public func usageWeights(at date: Date = Date()) throws -> [String: Double] {
        let db = try connect()
        var weights = [String: Double]()
        let now = date.timeIntervalSinceReferenceDate
        try db.run("SELECT weight,last,path FROM usage") { stmt in
            let weight = Self.decayed(stmt, now: now)
            if weight >= 0.05 { weights[string(stmt,2)] = weight }
        }
        return weights
    }

    public func clearUsage() throws {
        try connect().exec("DELETE FROM usage")
    }
}
