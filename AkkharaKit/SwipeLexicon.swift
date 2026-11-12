//
//  SwipeLexicon.swift
//  AkkharaKit
//
//  Maps words to KEY sequences rather than character sequences, and indexes
//  them for fast retrieval by a swipe's endpoints.
//
//  This is what makes swipe work on Khmer at all. The NiDA page carries only
//  28 character keys but Khmer needs ~74 characters, so a single path cannot
//  reach SHIFT-page characters. It does not need to: every key is exactly
//  {main, sub}, so a path yields a key sequence and the lexicon says which
//  character was meant. Measured over the 22,588 Khmer unigrams, 88.5% of
//  words have a key sequence no other word shares, and the worst collision is
//  five words — small enough that frequency and context ranking settle it.
//

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

struct SwipeLexicon {

    struct Entry {
        let word: String
        /// Key indices; UInt8 because no page has 256 character keys, and a
        /// Latin language's 30k words hold a quarter-million of them.
        let keys: [UInt8]
        let count: Int
    }

    /// Words are bucketed by the two things a swipe reports most reliably —
    /// where it started and where it stopped — plus length.
    struct Bucket: Hashable {
        let first: Int
        let last: Int
        let length: Int
    }

    /// Characters (and multi-scalar sub-labels) to the index of the key that
    /// carries them. Both a key's label and its sub-label map to that key.
    private(set) var charToKey: [String: Int] = [:]

    /// Number of character keys on the grid this lexicon was built for.
    let keyCount: Int

    /// Longest token in `charToKey`, in scalars. Cached because
    /// `keySequence(of:)` runs once per dictionary word at build time.
    private let maxTokenScalars: Int

    private var buckets: [Bucket: [Entry]] = [:]

    // MARK: - Key identification

    /// Whether a key contributes a character a swipe can pass through.
    ///
    /// Tested on the ACTION, not the label: the space bar has a non-empty
    /// label ("ខ្មែរ" / "English") and `isSpecial == false`, so a label-based
    /// filter would wrongly admit it and shift every later key index by one.
    ///
    /// Digit keys (the Khmer number row) are excluded: no word is swiped
    /// through them, and their sub-labels (៍ ័ ៏) would otherwise claim those
    /// signs away from the ់ key they are swiped through.
    static func isCharacterKey(_ key: Key) -> Bool {
        guard case .character = key.action else { return false }
        // The tablet's , and . keys (KeyboardLayouts.tablet) end words, not
        // part of them; left out, they leave every other key's index as it was.
        guard key.label != ",", key.label != "." else { return false }
        return key.label.unicodeScalars.first?.properties.numericType != .decimal
    }

    /// The grid's character keys in row-major order. **A key's position in
    /// this array is its key index** — the unit both this lexicon and the
    /// decoder's key-centre array are indexed by. Both must derive it from
    /// here, or they will silently disagree and decode nonsense.
    static func characterKeys(in grid: KeyboardGrid) -> [Key] {
        grid.flatMap { $0.filter(isCharacterKey) }
    }

    // MARK: - Building

    init(grid: KeyboardGrid) {
        let keys = Self.characterKeys(in: grid)
        keyCount = keys.count

        var map: [String: Int] = [:]
        for (index, key) in keys.enumerated() {
            // First key to claim a character keeps it, so a character that
            // appears twice on a page decodes to one stable key.
            if map[key.label] == nil { map[key.label] = index }
            if let sub = key.subLabel, map[sub] == nil { map[sub] = index }
            // Popup alternates decode as their host key: typing reachability
            // and swipe reachability are independent, so a character reached by
            // holding ផ is still swipeable by passing over ផ. Multi-scalar
            // alternates (ុំ, ុះ, ោះ) are shortcuts for characters that already
            // have keys, so words keep swiping through ុ → ម / ហ as typed.
            for alternate in key.alternates
            where map[alternate] == nil && alternate.unicodeScalars.count == 1 {
                map[alternate] = index
            }
        }
        charToKey = map
        maxTokenScalars = map.keys.map { $0.unicodeScalars.count }.max() ?? 1
    }

    // MARK: - Mapping

    /// The key sequence a word would be typed as, or nil when any part of it
    /// is unreachable on this grid.
    ///
    /// Matching is longest-token-first: `ាំ` (U+17B6 U+17C6) and `េះ`
    /// (U+17C1 U+17C7) are single sub-labels on single keys, and greedily
    /// matching their first scalar instead would split them into two keys and
    /// put every word containing them in the wrong bucket.
    func keySequence(of word: String) -> [Int]? {
        let scalars = Array(word.unicodeScalars)
        guard !scalars.isEmpty else { return nil }

        var keys: [Int] = []
        var index = 0
        while index < scalars.count {
            var matched = false
            var length = min(maxTokenScalars, scalars.count - index)
            while length > 0 {
                let token = String(String.UnicodeScalarView(scalars[index ..< index + length]))
                if let key = charToKey[token] {
                    keys.append(key)
                    index += length
                    matched = true
                    break
                }
                length -= 1
            }
            // An apostrophe has no key on the letters page: a contraction is
            // swiped as its letters ("dont" for don't) and the apostrophe comes
            // from the word.
            if !matched, Self.apostrophes.contains(scalars[index]) { index += 1; continue }
            guard matched else { return nil }
        }
        return keys.isEmpty ? nil : keys
    }

    private static let apostrophes: Set<Unicode.Scalar> = ["'", "\u{2019}"]

    /// Add a dictionary word. Words containing an unreachable character are
    /// silently dropped — that exclusion is exactly what produces the spec's
    /// 82.4% coverage figure, and is expected, not an error.
    mutating func insert(word: String, count: Int) {
        guard let keys = keySequence(of: word), let first = keys.first, let last = keys.last else { return }
        let bucket = Bucket(first: first, last: last, length: keys.count)
        buckets[bucket, default: []].append(Entry(word: word, keys: keys.map { UInt8($0) }, count: count))
    }

    /// Every entry, in no particular order.
    var entries: [Entry] { buckets.values.flatMap { $0 } }

    /// Whether `word` (as spelled) is already in the lexicon.
    func contains(_ word: String) -> Bool {
        guard let keys = keySequence(of: word), let first = keys.first, let last = keys.last else { return false }
        return buckets[Bucket(first: first, last: last, length: keys.count)]?.contains { $0.word == word } ?? false
    }

    // MARK: - Retrieval

    /// Every entry whose key sequence starts in `firstKeys`, ends in
    /// `lastKeys`, and has a length in `lengths`.
    func candidates(firstKeys: Set<Int>, lastKeys: Set<Int>, lengths: ClosedRange<Int>) -> [Entry] {
        var out: [Entry] = []
        for first in firstKeys {
            for last in lastKeys {
                for length in lengths {
                    if let found = buckets[Bucket(first: first, last: last, length: length)] {
                        out.append(contentsOf: found)
                    }
                }
            }
        }
        return out
    }
}
