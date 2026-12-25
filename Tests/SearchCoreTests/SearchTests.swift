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

    func testInitials() {
        let code = Entry(url: URL(fileURLWithPath: "/Applications/Visual Studio Code.app"), kind: .app)
        let other = Entry(url: URL(fileURLWithPath: "/work/Video Settings"), kind: .folder)
        let noise = Entry(url: URL(fileURLWithPath: "/work/devs.txt"), kind: .file)
        for query in ["VS", "vs", "Vs C", "vs co", " VS  Code ", "VSC", "vsco", "vscod", "vscode"] {
            checkEqual(Search.matches(query, in: [noise, code], limit: 1), [code])
        }
        checkEqual(Search.matches("vs code", in: [other, code]), [code])
        checkEqual(Search.matches("vs", in: [other]), [other])
        let exact = Entry(url: URL(fileURLWithPath: "/work/VS"), kind: .folder)
        checkEqual(Search.matches("vs", in: [code, exact, noise]), [exact, code, noise])
        for name in ["Monthly-Budget.pdf", "Monthly_Budget.xlsx", "MonthlyBudget.txt"] {
            let file = Entry(url: URL(fileURLWithPath: "/work/" + name), kind: .file)
            checkEqual(Search.matches("mb", in: [file]), [file])
        }
        precondition(Search.matches("vs", in: [Entry(clipboard: "Visual Studio")]).isEmpty)
        precondition(Search.matches("vs", in: [Entry(url: URL(fileURLWithPath: "/work/Very.s"), kind: .file)]).isEmpty)
        print("Passed initials, mixed queries, compact names and ranking.")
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

    func testFastMatching() {
        func file(_ name: String) -> Entry {
            Entry(url: URL(fileURLWithPath: "/Archive/" + name, isDirectory: false), kind: .file)
        }
        let mixed = file("東京 Report.pdf")
        let arabic = file("ملف العمل.txt")
        let entries = [mixed, arabic, file("Résumé.mp4")]
        for query in ["東京", "reprot", "report", "東京 repot", "archive/東京"] {
            checkEqual(Search.matches(query, in: entries).first?.id, mixed.id)
        }
        checkEqual(Search.matches("العمل", in: entries).first?.id, arabic.id)
        checkEqual(Search.matches("report", in: entries, clipboard: "report"),
                   Search.matches("report", in: [Entry(clipboard: "report")] + entries))
        var content = ["/Archive/Résumé.txt": "text", "/Archive/Résumé.srt": "srt",
                       "/Archive/Résumé.vtt": "vtt", "/Other/Résumé.vtt": "other"]
        let clip = entries[2]
        checkEqual(Search.matches("absent", in: entries, content: content).first?.excerpt, "Transcript · vtt")
        content[clip.id] = "direct"
        checkEqual(Search.matches("absent", in: entries, content: content).first?.excerpt, "direct")
        let overflow = (0..<1000).map { file("Project \($0).txt") }
        let favorite = overflow.last!
        checkEqual(Search.matches("project", in: overflow, limit: 1, usage: [favorite.id: 4]), [favorite])
        checkEqual(Search.matches("zzmissing", in: overflow, content: [favorite.id: "body"]).map(\.id), [favorite.id])
        print("Passed mixed scripts, clipboard, sidecar priority and late catalog hits.")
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
        let watch = FolderWatch(root) { _ in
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
        setbuf(stdout, nil)
        try await testRanking()
        if CommandLine.arguments.contains("--ranking-only") { return }
        try await testPersistence()
        if CommandLine.arguments.contains("--persistence-only") { return }
        let tests = SearchTests()
        tests.testMixedRanking()
        tests.testNestedPaths()
        tests.testInitials()
        tests.testFuzzy()
        tests.testFastMatching()
        try tests.testScan()
        try await testLiveUpdates()
        try await testContents()
        try await testDocuments()
        print("Passed mixed ranking, nested path and filesystem tests.")
    }
}
