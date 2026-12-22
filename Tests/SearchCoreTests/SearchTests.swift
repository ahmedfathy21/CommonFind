import Foundation
import SearchCore

@main struct SearchTests {
    func testMixedRanking() {
        let entries = [
            Entry(url: URL(fileURLWithPath: "/Users/demo/Notes.txt"), kind: .file),
            Entry(url: URL(fileURLWithPath: "/Applications/Notes.app"), kind: .app),
            Entry(clipboard: "my notes"),
            Entry(url: URL(fileURLWithPath: "/Projects/Notes Archive"), kind: .folder)
        ]
        checkEqual(Search.matches(" NOTES ", in: entries).map(\.kind), [.app, .file, .folder, .clipboard])
        checkEqual(Search.matches("notes", in: entries, limit: 1).first?.kind, .app)
        precondition(Search.matches("  ", in: entries).isEmpty)
    }

    func testNestedPaths() {
        let entry = Entry(url: URL(fileURLWithPath: "/work/Café/Report.pdf"), kind: .file)
        for query in ["report cafe", "cafe/report", "PDF work"] {
            checkEqual(Search.matches(query, in: [entry]), [entry])
        }
        precondition(Search.matches("report missing", in: [entry]).isEmpty)
    }

    func testFuzzy() {
        func file(_ name: String) -> Entry {
            Entry(url: URL(fileURLWithPath: "/work/Café/" + name), kind: .file)
        }
        let report = file("Annual Report.pdf")
        for term in ["reprot", "repot", "repoort", "repprt", "rpt", "cafe reprot", "anual pdf"] {
            checkEqual(Search.matches(term, in: [report]), [report])
        }
        checkEqual(Search.matches("qbr", in: [file("Quarterly Budget Review.docx")]).count, 1)
        let literal = file("Reprot")
        let prefix = file("Reprot Draft")
        checkEqual(Search.matches("reprot", in: [report, prefix, literal]), [literal, prefix, report])
        checkEqual(Search.matches("reprot", in: [report, literal], limit: 1), [literal])
        for term in ["rp", "zzzz", "cafe/reprot", "reprot absent"] {
            precondition(Search.matches(term, in: [report]).isEmpty)
        }
        precondition(Search.matches("reprot", in: [Entry(clipboard: "report")]).isEmpty)
        checkEqual(Search.matches("résmué", in: [file("Résumé.pdf")]).count, 1)
        print("Passed fuzzy ranking, abbreviations, typos and literal exclusions.")
    }

    func testScan() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let folder = root.appendingPathComponent("Sample")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for file in ["Sample/readme.txt", ".hidden"] {
            try Data().write(to: root.appendingPathComponent(file))
        }
        let scan = Scan.read([root, folder])
        checkEqual(scan.entries.map(\.name), ["readme.txt", "Sample"])
        checkEqual(scan.skipped, 0)
        checkEqual(Scan.read([root], recursive: false).entries.map(\.kind), [.folder])
    }
}

func checkEqual<T: Equatable>(_ a: T, _ b: T, line: UInt = #line) {
    precondition(a == b, "Line \(line): \(a) differs from \(b)")
}

extension SearchTests {
    @MainActor
    static func testLiveUpdates() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        let nested = root.appendingPathComponent("Nested")
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        var names = [String]()
        let watch = FolderWatch(root) {
            names = Scan.combine([Scan.read([root]), Scan.read([nested])]).entries.map(\.name)
        }
        precondition(watch != nil)
        defer { withExtendedLifetime(watch) {} }
        func expect(_ expected: [String]) async throws {
            for _ in 0..<100 {
                if names == expected { return }
                try await Task.sleep(for: .milliseconds(100))
            }
            checkEqual(names, expected)
        }
        let first = nested.appendingPathComponent("alpha")
        let second = nested.appendingPathComponent("beta")
        try Data().write(to: first)
        try await expect(["alpha", "Nested"])
        try fm.moveItem(at: first, to: second)
        try await expect(["beta", "Nested"])
        try fm.removeItem(at: second)
        try await expect(["Nested"])
        print("Passed live creation, rename, deletion and overlapping roots.")
    }

    static func main() async throws {
        let tests = SearchTests()
        tests.testMixedRanking()
        tests.testNestedPaths()
        tests.testFuzzy()
        try tests.testScan()
        try await testLiveUpdates()
        print("Passed mixed ranking, nested path and filesystem tests.")
    }
}
