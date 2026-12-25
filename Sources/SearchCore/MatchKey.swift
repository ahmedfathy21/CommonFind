import Foundation

// Presence bits are a necessary condition, never a score. Collisions only
// admit extra candidates. Non-ASCII text takes the original Unicode path.
struct MatchKey: Hashable, Sendable {
    let bits: UInt64

    private static let unicode = UInt64(1) << 63
    var ascii: Bool { bits & Self.unicode == 0 }

    init(_ folded: String, query: Bool = false) {
        var mask: UInt64 = 0
        for byte in folded.utf8 {
            if byte >= 128 || byte == 13 {
                mask = Self.unicode
                // Index every canonical scalar. In queries use only one bit
                // per grapheme so a single typo cannot lose multiple bits.
                let normalized = folded.decomposedStringWithCanonicalMapping
                if query {
                    for character in normalized {
                        if let first = character.unicodeScalars.first {
                            mask |= UInt64(1) << (first.value % 63)
                        }
                    }
                } else {
                    for scalar in normalized.unicodeScalars {
                        mask |= UInt64(1) << (scalar.value % 63)
                    }
                }
                break
            }
            mask |= UInt64(1) << (byte % 63)
        }
        bits = mask
    }

    func missing(from field: MatchKey) -> UInt64 {
        bits & ~Self.unicode & ~field.bits
    }

    func contains(_ query: MatchKey) -> Bool {
        query.missing(from: self) == 0
    }
}

// Avoid hashing every full path on every content query. A set bit still
// requires an exact dictionary lookup. Hashes never leave this process.
struct HitFilter {
    private var words = [UInt64](repeating: 0, count: 256)

    mutating func insert(_ hash: Int) {
        words[(hash >> 6) & 255] |= 1 << (hash & 63)
    }

    func mayContain(_ hash: UInt16) -> Bool {
        words[Int(hash >> 6) & 255] & (1 << (hash & 63)) != 0
    }
}

struct Literal {
    let text: String
    let key: MatchKey
    let bytes: [UInt8]

    init(_ text: String) {
        self.text = text
        key = MatchKey(text, query: true)
        bytes = Array(text.utf8)
    }

    // Fast negative check for ASCII needles. Verify mixed-script hits
    // with the same Unicode comparison as the general path.
    func occurs(in value: String, key field: MatchKey) -> Bool {
        guard field.contains(key) else { return false }
        if key.ascii,
           let result = value.utf8.withContiguousStorageIfAvailable({ haystack in
               guard !bytes.isEmpty, haystack.count >= bytes.count else { return false }
               return bytes.withUnsafeBufferPointer { needle in
                   memmem(haystack.baseAddress!, haystack.count, needle.baseAddress!, needle.count) != nil
               }
           }) { return result && (field.ascii || value.contains(text)) }
        return value.contains(text)
    }
}
