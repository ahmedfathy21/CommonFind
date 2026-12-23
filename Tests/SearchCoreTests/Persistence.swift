import Foundation
import SearchCore

extension SearchTests {
    @MainActor
    static func testPersistence() async throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        let root = tmp.appendingPathComponent("Search", isDirectory: true)
        let db = tmp.appendingPathComponent("Private/catalog.sqlite")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        func write(_ name: String, _ body: String) throws {
            try Data(body.utf8).write(to: root.appendingPathComponent(name))
        }
        for n in 0..<100 { try write("note\(n).txt", "sample number \(n)") }
        func start(_ store: ContentIndex) async throws -> CatalogSnapshot {
            try await store.start(apps: [], folders: [root], contents: true, speech: false)
        }
        do {
            let first = ContentIndex(databaseURL: db)
            let snapshot = try await start(first)
            checkEqual(snapshot.entries.count, 100)
            await first.extractPending { _,_ in }
            checkEqual(await first.extractions, 100)
            checkEqual(await first.hits("sample").count, 100)
        }
        try await Task.sleep(for: .milliseconds(900))
        let store = ContentIndex(databaseURL: db)
        let restored = try await start(store)
        await store.extractPending { _,_ in }
        checkEqual(await store.scans, 0)
        checkEqual(await store.extractions, 0)
        checkEqual(restored.entries.count, 100)
        checkEqual(await store.hits("sample").count, 100)
        print("Restored 100 files with no scans or extractions.")
        let source = restored.cursors.keys.first!
        var pending = Changes()
        var watch: FolderWatch? = FolderWatch(source, since: restored.cursors[source]!) { pending.merge($0) }
        precondition(watch != nil)
        func drain(_ text: String, _ expected: Int, _ timeout: Int = 100) async throws {
            for _ in 0..<timeout {
                try await Task.sleep(for: .milliseconds(100))
                if pending.rescan || !pending.paths.isEmpty {
                    let batch = pending
                    pending = Changes()
                    _ = try await store.apply(batch, root: source)
                    await store.extractPending { _,_ in }
                }
                if await store.hits(text).count == expected { return }
            }
            checkEqual(await store.hits(text).count, expected)
        }
        try await drain("sample", 100, 12)
        try await Task.sleep(for: .seconds(1))
        try await drain("sample",100)
        let before = await store.extractions
        checkEqual(before, 0)
        try write("note8.txt", "peachy number 8")
        try await drain("peachy", 1)
        checkEqual(await store.extractions - before, 1)
        checkEqual(await store.scans, 0)
        checkEqual(await store.hits("sample").count, 99)
        print("One same-length edit, one extraction, no root scan.")
        try fm.moveItem(at: root.appendingPathComponent("note8.txt"), to: root.appendingPathComponent("renamed.txt"))
        for _ in 0..<50 {
            try await drain("peachy", 1)
            if await store.hits("peachy").keys.first?.hasSuffix("/renamed.txt") == true { break }
        }
        checkEqual(await store.hits("peachy").keys.first?.hasSuffix("/renamed.txt"), true)
        try fm.removeItem(at: root.appendingPathComponent("renamed.txt"))
        try await drain("peachy", 0)
        try fm.createDirectory(at: root.appendingPathComponent("New"), withIntermediateDirectories: true)
        try write("New/inside.txt", "subtree")
        try await drain("subtree",1)
        try fm.removeItem(at: root.appendingPathComponent("New"))
        try await drain("subtree",0)
        checkEqual(await store.scans, 0)
        watch = nil
        print("Rename, delete, subtree addition and removal passed.")
        try write("offline.txt", "offlinechange")
        try await Task.sleep(for: .seconds(1))
        let reopened = ContentIndex(databaseURL: db)
        let cold = try await start(reopened)
        var history = Changes()
        let replay = FolderWatch(source, since: cold.cursors[source]!) { history.merge($0) }
        defer { withExtendedLifetime(replay) {} }
        for _ in 0..<100 {
            try await Task.sleep(for: .milliseconds(100))
            if history.rescan || !history.paths.isEmpty {
                let batch = history
                history = Changes()
                _ = try await reopened.apply(batch, root: source)
                await reopened.extractPending { _,_ in }
                if await reopened.hits("offlinechange").count == 1 { break }
            }
        }
        checkEqual(await reopened.hits("offlinechange").count, 1)
        print("Offline replay passed. Recovery scans:", await reopened.scans)
        let sibling = tmp.appendingPathComponent("Sibling", isDirectory: true)
        try fm.createDirectory(at: sibling, withIntermediateDirectories: true)
        try Data("nectarine".utf8).write(to: sibling.appendingPathComponent("another.txt"))
        let oldScans = await reopened.scans
        let oldReads = await reopened.extractions
        _ = try await reopened.start(apps: [], folders: [root,sibling], contents: true, speech: false)
        await reopened.extractPending { _,_ in }
        checkEqual(await reopened.scans - oldScans, 1)
        checkEqual(await reopened.extractions - oldReads, 1)
        checkEqual(await reopened.hits("nectarine").count, 1)
        _ = try await start(reopened)
        await reopened.extractPending { _,_ in }
        checkEqual(await reopened.hits("nectarine").count, 0)
        checkEqual(await reopened.hits("sample").count, 99)
        checkEqual(await reopened.scans - oldScans, 1)
        checkEqual(await reopened.extractions - oldReads, 1)
        print("Adding and removing another root preserved the existing folder.")
        var recovery = Changes()
        recovery.rescan = true
        _ = try await reopened.apply(recovery, root: source)
        await reopened.extractPending { _,_ in }
        checkEqual(await reopened.extractions - oldReads, 1)
        print("Recovery scan reused existing text.")
        try await reopened.configure(contents: false, speech: false)
        let disabled = ContentIndex(databaseURL: db)
        _ = try await disabled.start(apps: [], folders: [root], contents: false, speech: false)
        checkEqual(await disabled.hits("sample").count,0)
        _ = try await disabled.start(apps: [], folders: [], contents: true, speech: false)
        checkEqual(await disabled.hits("sample").count,0)
        print("Disabling text and removing search scope passed.")
    }
}
