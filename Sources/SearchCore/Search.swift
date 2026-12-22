import Foundation

public struct Entry: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable {
        case folder = "Folder", file = "File", app = "Application", clipboard = "Clipboard"
    }
    public let url: URL?
    public let kind: Kind
    public let name: String
    public let parent: String
    private let title: String
    private let path: String
    private let abbreviations: Abbreviations
    public var id: String { url?.path ?? "clipboard" }

    public init(url: URL, kind: Kind) {
        self.url = url
        self.kind = kind
        name = (kind == .app ? url.deletingPathExtension() : url).lastPathComponent
        parent = (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
        title = Self.fold(name)
        let stem = kind == .file ? url.deletingPathExtension().lastPathComponent : name
        abbreviations = Abbreviations(stem)
        path = Self.fold(parent)
    }

    public init(clipboard: String) {
        url = nil
        kind = .clipboard
        name = clipboard
        parent = "Current clipboard · Return to copy"
        title = Self.fold(name)
        abbreviations = Abbreviations("")
        path = ""
    }

    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    func score(_ query: String, words: [Term]) -> Int? {
        if title == query { return 0 }
        if title.hasPrefix(query) { return 1 }
        if title.contains(query) { return 3 }
        var rank = 2
        var usedInitials = false
        for term in words where !title.contains(term.text) {
            let word = term.text
            if abbreviations.matches(word) {
                usedInitials = true
            } else if path.contains(word) || word.contains("/") && (path + "/" + title).contains(word) {
                rank = max(rank, 4)
            } else if kind != .clipboard, let fuzzy = term.fuzzyRank(in: title) {
                rank = max(rank, fuzzy)
            } else {
                return nil
            }
        }
        return usedInitials ? rank : max(3, rank)
    }
}

public enum Search {
    public static func matches(_ query: String, in entries: [Entry], limit: Int = 200) -> [Entry] {
        let key = Entry.fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !key.isEmpty, limit > 0 else { return [] }
        let words = key.split(whereSeparator: { $0.isWhitespace }).map(Term.init)
        var buckets = Array(repeating: [Entry](), count: 16)
        for entry in entries {
            if Task.isCancelled { return [] }
            if let rank = entry.score(key, words: words), buckets[rank].count < limit {
                buckets[rank].append(entry)
            }
        }
        return Array(buckets.joined().prefix(limit))
    }
}

public struct Scan: Sendable {
    public var entries: [Entry] = []
    public var skipped = 0
    public init() {}

    public static func read(_ roots: [URL], recursive: Bool = true) -> Scan {
        let fm = FileManager.default
        var result = Scan()
        var seen = Set<String>()
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
        var options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
        if !recursive { options.insert(.skipsSubdirectoryDescendants) }
        for root in roots {
            guard let files = fm.enumerator(at: root, includingPropertiesForKeys: keys,
                options: options, errorHandler: { _, _ in result.skipped += 1; return true })
            else { result.skipped += 1; continue }
            for case let url as URL in files {
                if Task.isCancelled { return Scan() }
                guard seen.insert(url.path).inserted else {
                    if recursive { files.skipDescendants() }
                    continue
                }
                guard let info = try? url.resourceValues(forKeys: Set(keys)) else {
                    result.skipped += 1
                    continue
                }
                let kind: Entry.Kind
                if info.isDirectory == true && info.isSymbolicLink != true {
                    if url.pathExtension.lowercased() == "app" {
                        kind = .app
                        if recursive { files.skipDescendants() }
                    } else {
                        kind = info.isPackage == true ? .file : .folder
                    }
                } else { kind = .file }
                result.entries.append(Entry(url: url, kind: kind))
            }
        }
        result.entries.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return result
    }
}

extension Scan {
    public static func combine(_ scans: [Scan]) -> Scan {
        var result = Scan()
        var paths = Set<String>()
        for scan in scans {
            result.skipped += scan.skipped
            for entry in scan.entries where paths.insert(entry.id).inserted {
                result.entries.append(entry)
            }
        }
        result.entries.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return result
    }
}
