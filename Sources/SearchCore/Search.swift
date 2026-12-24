import Foundation

public struct Entry: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable {
        case folder = "Folder", file = "File", app = "Application", clipboard = "Clipboard"
    }
    public let url: URL?
    public let kind: Kind
    public let name: String
    public let parent: String
    public let modified: Date?
    let size: Int?
    public internal(set) var excerpt: String?
    private let title: String
    private let path: String
    private let abbreviations: Abbreviations
    public let id: String

    public init(url: URL, kind: Kind, modified: Date? = nil, size: Int? = nil) {
        self.modified = modified
        self.size = size
        self.url = url
        id = url.path
        self.kind = kind
        name = (kind == .app ? url.deletingPathExtension() : url).lastPathComponent
        parent = (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
        title = Self.fold(name)
        let stem = kind == .file ? url.deletingPathExtension().lastPathComponent : name
        abbreviations = Abbreviations(stem)
        path = Self.fold(parent)
    }

    public init(clipboard: String) {
        modified = nil
        size = nil
        url = nil
        id = "clipboard"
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
    public static func matches(_ query: String, in entries: [Entry], limit: Int = 200, content: [String: String] = [:], usage: [String: Double] = [:]) -> [Entry] {
        let key = Entry.fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !key.isEmpty, limit > 0 else { return [] }
        let words = key.split(whereSeparator: { $0.isWhitespace }).map(Term.init)
        var buckets = Array(repeating: [Entry](), count: 17)
        var learned: [(score: Double, hit: Entry)] = []
        for entry in entries {
            if Task.isCancelled { return [] }
            let nameRank = entry.score(key, words: words)
            var hit = entry
            if !content.isEmpty && entry.kind == .file {
                hit.excerpt = content[entry.id]
                if hit.excerpt == nil, let url = entry.url, Extract.media.contains(url.pathExtension.lowercased()) {
                    for ext in ["vtt","srt","txt"] {
                        if let caption = content[url.deletingPathExtension().appendingPathExtension(ext).path] {
                            hit.excerpt = "Transcript · " + caption
                            break
                        }
                    }
                }
            }
            guard nameRank != nil || hit.excerpt != nil else { continue }
            let rank = min(nameRank.map { $0 >= 4 ? $0 + 1 : $0 } ?? 16, hit.excerpt == nil ? 16 : 4)
            // Apply personalization before truncation, even for a favorite
            // beyond the first 200 results. Protect exact names and keep
            // content, path and fuzzy hits below literal name matches.
            if !usage.isEmpty, let weight = usage[entry.id], weight > 0 {
                let floor = rank == 0 ? -3.0 : (rank <= 3 ? 0.01 : 3.01)
                let boost = min(2.75, Double(rank) - floor) * (weight / (weight + 2))
                learned.append((Double(rank) - boost, hit))
            } else if buckets[rank].count < limit {
                buckets[rank].append(hit)
            }
        }
        guard !learned.isEmpty else { return Array(buckets.joined().prefix(limit)) }
        learned.sort { $0.score < $1.score }
        var result = [Entry]()
        var next = 0
        for (rank, bucket) in buckets.enumerated() {
            while next < learned.count && learned[next].score <= Double(rank) {
                result.append(learned[next].hit)
                if result.count == limit { return result }
                next += 1
            }
            result.append(contentsOf: bucket.prefix(limit - result.count))
            if result.count == limit { break }
        }
        return result
    }
}

public struct Scan: Sendable {
    public var entries: [Entry] = []
    public var skipped = 0
    public init() {}

    static func inspect(_ url: URL) -> Entry? {
        guard let info = try? url.resourceValues(forKeys: [.isHiddenKey, .isDirectoryKey, .isSymbolicLinkKey, .isPackageKey, .contentModificationDateKey, .fileSizeKey]),
              info.isHidden != true else { return nil }
        let dir = info.isDirectory == true && info.isSymbolicLink != true
        let kind: Entry.Kind = dir && url.pathExtension.lowercased() == "app" ? .app :
            (dir && info.isPackage != true ? .folder : .file)
        return Entry(url: URL(fileURLWithPath: url.path, isDirectory: dir), kind: kind,
                     modified: info.contentModificationDate, size: info.fileSize)
    }

    // Keep the same scope for initial scans, moved subtrees and live events.
    public static func homeIncludes(_ path: String, root: String) -> Bool {
        guard path.hasPrefix(root + "/") else { return true }
        return !excludedFromHome(path, root: root) &&
            !path.dropFirst(root.count + 1).split(separator: "/").contains { $0.hasPrefix(".") }
    }

    static func excludedFromHome(_ path: String, root: String) -> Bool {
        let parts = path.dropFirst(root.count + 1).split(separator: "/")
        return parts.first == "Library" || parts.contains { ["node_modules", "venv", "DerivedData", "Pods"].contains($0) }
    }

    public static func read(_ roots: [URL], recursive: Bool = true, homeRoot: String? = nil) -> Scan {
        let fm = FileManager.default
        var result = Scan()
        var seen = Set<String>()
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey]
        var options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
        if !recursive { options.insert(.skipsSubdirectoryDescendants) }
        for root in roots {
            guard let files = fm.enumerator(at: root, includingPropertiesForKeys: keys,
                options: options, errorHandler: { _, _ in result.skipped += 1; return true })
            else { result.skipped += 1; continue }
            for case let url as URL in files {
                if Task.isCancelled { return Scan() }
                if let homeRoot, excludedFromHome(url.path, root: homeRoot) {
                    files.skipDescendants()
                    continue
                }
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
                result.entries.append(Entry(url: url, kind: kind, modified: info.contentModificationDate, size: info.fileSize))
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
