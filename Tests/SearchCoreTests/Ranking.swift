import Foundation
import SearchCore

extension SearchTests {
    static func testRanking() async throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = temp.appendingPathComponent("Work")
        let database = temp.appendingPathComponent("Index/catalog.sqlite")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }
        let names = ["Plan A.txt", "Plan B.txt", "Annual plan.txt", "Plan", "Other.txt"]
        for name in names { try Data("contentprobe".utf8).write(to: folder.appendingPathComponent(name)) }
        for app in ["Code Alpha.app", "Code Beta.app"] {
            try fm.createDirectory(at: folder.appendingPathComponent(app), withIntermediateDirectories: true)
        }
        let t = Date(timeIntervalSinceReferenceDate: 750000000)
        func load(_ store: ContentIndex) async throws -> [Entry] {
            let snapshot = try await store.start(apps: [], folders: [folder], contents: true, speech: false)
            return snapshot.entries
        }
        let first = ContentIndex(databaseURL: database)
        let files = try await load(first)
        await first.extractPending { _,_ in }
        func item(_ name: String) -> Entry { files.first { $0.name == name }! }
        let alpha = item("Plan A.txt")
        let beta = item("Plan B.txt")
        let annual = item("Annual plan.txt")
        let app = item("Code Beta")
        checkEqual(Search.matches("plan", in: files).map(\.name), ["Plan", "Plan A.txt", "Plan B.txt", "Annual plan.txt"])
        try await first.recordOpen(Entry(clipboard: "never save"), at: t)
        try await first.recordOpen(Entry(url: folder, kind: .folder), at: t)
        try await first.recordOpen(Entry(url: temp.appendingPathComponent("unknown.txt"), kind: .file), at: t)
        checkEqual(try await first.usageWeights(at: t), [:])
        try await first.recordOpen(alpha, at: t)
        try await first.recordOpen(app, at: t)
        for _ in 0..<4 { try await first.recordOpen(beta, at: t) }
        for _ in 0..<30 { try await first.recordOpen(item("Other.txt"), at: t) }
        let store = ContentIndex(databaseURL: database)
        let restored = try await load(store)
        checkEqual(await store.scans, 0)
        var usage = try await store.usageWeights(at: t)
        checkEqual(usage[beta.id], 4)
        checkEqual(Search.matches("code", in: restored, usage: usage).first?.name, "Code Beta")
        checkEqual(Search.matches("plan", in: restored, usage: usage).map(\.name),
                   ["Plan", "Plan B.txt", "Plan A.txt", "Annual plan.txt"])
        checkEqual(Search.matches("plan", in: restored, content: [item("Other.txt").id: "plan"], usage: usage).last?.name, "Other.txt")
        print("Passed priority, exact match, nonmatch exclusion, content bounds and database reopen.")

        let later = t.addingTimeInterval(14 * 86400)
        checkEqual(try await store.usageWeights(at: later)[beta.id], 2)
        let month = later.addingTimeInterval(28 * 86400)
        try await store.recordOpen(alpha, at: month)
        usage = try await store.usageWeights(at: month)
        checkEqual(Search.matches("plan", in: restored, usage: usage)[1].name, "Plan A.txt")
        for _ in 0..<8 { try await store.recordOpen(annual, at: month) }
        usage = try await store.usageWeights(at: month)
        checkEqual(Search.matches("plan", in: [annual,item("Plan"),Entry(url:temp.appendingPathComponent("Plan C"),kind:.file)], usage: usage).map(\.name),
                   ["Plan", "Annual plan.txt", "Plan C"])
        let many = (0..<250).map { Entry(url: temp.appendingPathComponent("Plan \($0)"), kind: .file) }
        checkEqual(Search.matches("plan", in: many + [alpha], limit: 1, usage: usage).first?.id, alpha.id)
        print("Passed time decay, habit changes and promotion before result limits.")

        try Data("changed contentprobe".utf8).write(to: alpha.url!)
        var edit = Changes()
        edit.paths = [alpha.id]
        _ = try await store.apply(edit, root: alpha.url!.deletingLastPathComponent())
        checkEqual(try await store.usageWeights(at: month)[alpha.id], usage[alpha.id])
        try fm.removeItem(at: alpha.url!)
        _ = try await store.apply(edit, root: alpha.url!.deletingLastPathComponent())
        checkEqual(try await store.usageWeights(at: month)[alpha.id], nil)
        let retained = await store.hits("contentprobe")
        // Only the three remaining .txt files have searchable bodies.
        checkEqual(retained.count, 3)
        try await store.clearUsage()
        checkEqual(try await store.usageWeights(at: month), [:])
        checkEqual(await store.hits("contentprobe"), retained)
        try await store.recordOpen(app, at: month)
        _ = try await store.start(apps: [], folders: [], contents: true, speech: false)
        checkEqual(try await store.usageWeights(at: month), [:])
        print("Passed edits, deletion, history reset, content retention and scope removal.")
    }
}
