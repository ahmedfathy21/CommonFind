import Foundation
import SearchCore

// Deterministic catalogs, built outside the timed section. No user files.
let mixed = CommandLine.arguments.contains("--mixed")
let names = ["Budget Report", "Invoice", "Meeting Notes", "Quarterly Review",
             "Visual Studio Code", "Screenshot", "project", "Proposal"]
let queries = ["doc", "budget", "VS Code", "report", "reprot", "invoice", "feb", "zzmissing"]
    + (mixed ? ["東京", "ملف", "project 39/visual", "documents/project 42", "a"] : [])
let formats = ["pdf", "txt", "md", "mp4", "png", "csv", "docx"]
let directories = ["Documents", "Downloads", "Desktop", "Pictures", "Archive"]
let extras = ["Café", "東京", "ملف", "Annual", "Résumé", "Q4", "April", "New"]
var entries: [Entry] = []
let sizes = [10_000, 100_000, 250_000]
entries.reserveCapacity(sizes.last!)
for size in sizes {
    for i in entries.count..<size {
        let name = names[i % names.count]
        let folder = mixed ? directories[i % directories.count] : "Documents"
        let file = mixed ? "\(name) \(extras[i / 11 % extras.count]) \(i).\(formats[i % formats.count])" : "\(name) \(i).pdf"
        let path = "/Users/sample/\(folder)/Project \(i % 97)/\(file)"
        entries.append(Entry(url: URL(fileURLWithPath: path, isDirectory: false), kind: .file))
    }
    var content = [String: String]()
    var usage = [String: Double]()
    if mixed {
        for i in stride(from: 0, to: size, by: size / 200) {
            content[entries[i].id] = "Sample excerpt"
            usage[entries[i].id] = 3
        }
    }
    print("\(size) entries, median ms over three runs per query")
    for q in queries {
        var samples = [Double]()
        var ids: [String]?
        for _ in 0..<3 {
            let start = ProcessInfo.processInfo.systemUptime
            let hits = Search.matches(q, in: entries, content: content, usage: usage)
            samples.append(1000 * (ProcessInfo.processInfo.systemUptime - start))
            let result = hits.map(\.id)
            if let ids { precondition(result == ids) }
            ids = result
        }
        print(q, String(format: "%.2f", samples.sorted()[1]), "ms,", ids!.count, "results")
    }
    fflush(stdout)
}
