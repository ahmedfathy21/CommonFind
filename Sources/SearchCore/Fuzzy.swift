import Foundation

// Build the keys once during indexing. "Visual Studio Code" yields
// "vsc" and "vscode", so progressively typing VS → VSC → VSCo works.
struct Abbreviations: Hashable, Sendable {
    private let initials: String
    private let expanded: String

    init(_ name: String) {
        var starts: [String.Index] = []
        var previous: Character?
        var end = name.startIndex
        for i in name.indices {
            let c = name[i]
            if c.isLetter || c.isNumber {
                if previous == nil || (previous?.isLowercase == true && c.isUppercase) {
                    starts.append(i)
                }
                previous = c
                end = name.index(after: i)
            } else {
                previous = nil
            }
        }
        guard starts.count >= 2, let last = starts.last else {
            initials = ""
            expanded = ""
            return
        }
        let prefix = String(starts.dropLast().map { name[$0] })
        initials = Entry.fold(prefix + String(name[last]))
        expanded = Entry.fold(prefix + name[last..<end])
    }

    func matches(_ word: String) -> Bool {
        guard !initials.isEmpty, word.count >= 2 else { return false }
        return initials.hasPrefix(word) || expanded.hasPrefix(word)
    }
}

struct Term {
    let text: String
    private let letters: [Character]

    init(_ text: Substring) {
        self.text = String(text)
        // Paths stay literal. Bound work for pasted text and short queries.
        letters = (3...48).contains(text.count) && !text.contains("/") ? Array(text) : []
    }

    func fuzzyRank(in name: String) -> Int? {
        guard !letters.isEmpty else { return nil }
        let chars = Array(name)
        let n = letters.count
        guard chars.count >= n - 1 else { return nil }
        var best: Int?
        var initialCount = 0
        for start in chars.indices {
            let boundary = start == 0 || !(chars[start - 1].isLetter || chars[start - 1].isNumber)
            if boundary && chars[start] == letters[initialCount] {
                initialCount += 1
                if initialCount == n { return min(best ?? 6, 6) }
            }
            if boundary && n >= 4 && oneEditPrefix(chars[start...]) {
                return 5
            }
            // Prefer compact abbreviations to scattered letters.
            guard chars[start] == letters[0], chars.count - start >= n else { continue }
            var matched = 1
            for i in (start + 1)..<min(chars.count, start + 3 * n) where chars[i] == letters[matched] {
                matched += 1
                if matched == n {
                    let gaps = i + 1 - start - n
                    let rank = 7 + min(6, gaps) + (boundary ? 0 : 2)
                    best = min(best ?? rank, rank)
                    break
                }
            }
        }
        return best
    }

    // At the first mismatch, at most one insertion, deletion, substitution
    // or adjacent swap is allowed. The rest of the prefix must match.
    private func oneEditPrefix(_ candidate: ArraySlice<Character>) -> Bool {
        guard candidate.count >= letters.count - 1 else { return false }
        var i = 0
        let base = candidate.startIndex
        while i < min(candidate.count, letters.count), letters[i] == candidate[base + i] { i += 1 }
        if i == letters.count { return true }
        let tail = candidate.dropFirst(i)
        let remaining = letters.dropFirst(i + 1)
        if tail.starts(with: remaining) || tail.dropFirst().starts(with: remaining)
            || tail.dropFirst().starts(with: letters.dropFirst(i)) { return true }
        return i + 1 < letters.count && tail.count >= 2
            && letters[i] == candidate[base + i + 1] && letters[i + 1] == candidate[base + i]
            && tail.dropFirst(2).starts(with: remaining.dropFirst())
    }
}
