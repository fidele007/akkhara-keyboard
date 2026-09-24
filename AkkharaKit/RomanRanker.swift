//
//  RomanRanker.swift
//  AkkharaKit
//
//  Dictionary-first roman→Khmer ranking for the suggestion bar and the
//  "Space → ខ្មែរ" auto-commit. Swift twin of
//  ml/roman2khmer/comparison/dictionary_ranker.py; keep the two in lockstep
//  (weights included) so comparison/compare_ranker.py measures what ships.
//
//  Candidates come from every romanisation in the bundled unigram table:
//  exact matches, fuzzy matches (the caller's keyboard-aware BK-tree search)
//  and prefix completions. Each scores channel × P(word | previous two
//  words), the latter a stupid-backoff estimate from the bi-/tri-gram counts.
//  Measured against the Roman2Khmer model on corpus-weighted input, this
//  ranks the intended word first far more often (see compare_ranker.py).
//

import Foundation

struct RomanRanker {

    /// How the input matched a candidate's romanisation.
    enum Match: Equatable {
        case exact
        case fuzzy
        /// The romanisation starts with the input: the word is still being typed.
        case prefix
    }

    struct Candidate: Equatable {
        let word: String
        let score: Double
        let match: Match
    }

    /// Channel weight per keyboard-aware edit for a fuzzy match.
    static let fuzzyWeightPerEdit = 0.05
    /// Channel weight for a word whose romanisation merely starts with the input.
    static let prefixWeight = 0.1
    /// Stupid-backoff discount per dropped context word.
    static let backoff = 0.4
    /// Most frequent prefix completions scored per keystroke; a one- or
    /// two-letter prefix can match thousands of words.
    static let prefixCandidates = 40
    /// Space auto-commits the top exact match only when it out-scores every
    /// other exact candidate by this factor.
    static let autoCommitMargin = 20.0

    /// Sentence-start token in the n-gram tables.
    static let sentenceStart = "<s>"

    private let romanToWords: [String: [String]]
    private let sortedRomans: [String]
    private let counts: [String: Int]
    private let total: Double

    /// `entries` pairs each romanisation with a Khmer word it spells (a
    /// romanisation may spell several words); `counts` holds the unigram
    /// counts used to rank them.
    init(entries: [(roman: String, word: String)], counts: [String: Int]) {
        var romanToWords: [String: [String]] = [:]
        for (roman, word) in entries where !roman.isEmpty {
            if romanToWords[roman]?.contains(word) != true {
                romanToWords[roman, default: []].append(word)
            }
        }
        self.romanToWords = romanToWords
        self.sortedRomans = romanToWords.keys.sorted()
        self.counts = counts
        self.total = Double(max(counts.values.reduce(0, +), 1))
    }

    /// Words spelled exactly by `roman`.
    func words(spelledBy roman: String) -> [String] {
        romanToWords[roman] ?? []
    }

    /// Ranked Khmer candidates for the (lowercased) roman input `typed`.
    /// `fuzzy` holds the romanisations within edit tolerance of `typed` and
    /// their keyboard-aware distances (0 = exact). `prevOne`/`prevTwo` are
    /// n-gram context tokens, `prevTwo` the immediately preceding one, with
    /// "<s>" at a sentence start. `counts(keys, gram)` returns the stored
    /// counts of those n-gram keys. A nil `limit` returns every candidate.
    func rank(_ typed: String, fuzzy: [(roman: String, distance: Int)],
              prevOne: String, prevTwo: String,
              counts ngramCounts: (_ keys: [String], _ gram: Int32) -> [String: Int],
              limit: Int? = 6) -> [Candidate] {
        // A word reachable several ways keeps its strongest match.
        var channels: [String: (weight: Double, match: Match)] = [:]
        func offer(_ word: String, _ weight: Double, _ match: Match) {
            if weight > channels[word]?.weight ?? 0 { channels[word] = (weight, match) }
        }

        for result in fuzzy {
            let isExact = result.distance == 0
            let weight = isExact ? 1.0 : pow(Self.fuzzyWeightPerEdit, Double(result.distance))
            for word in words(spelledBy: result.roman) {
                offer(word, weight, isExact ? .exact : .fuzzy)
            }
        }
        for word in prefixCompletions(of: typed) {
            offer(word, Self.prefixWeight, .prefix)
        }
        guard !channels.isEmpty else { return [] }

        let candidates = Array(channels.keys)
        let trigrams = ngramCounts(candidates.map { "\(prevOne) \(prevTwo) \($0)" }, 3)
        let bigrams = ngramCounts(candidates.map { "\(prevTwo) \($0)" } + ["\(prevOne) \(prevTwo)"], 2)
        let triContext = bigrams["\(prevOne) \(prevTwo)"] ?? 0
        let biContext = ngramCounts([prevTwo], 1)[prevTwo] ?? 0

        var ranked: [Candidate] = []
        for word in candidates {
            let probability: Double
            if let tri = trigrams["\(prevOne) \(prevTwo) \(word)"], tri > 0, triContext > 0 {
                probability = Double(tri) / Double(triContext)
            } else if let bi = bigrams["\(prevTwo) \(word)"], bi > 0, biContext > 0 {
                probability = Self.backoff * Double(bi) / Double(biContext)
            } else {
                probability = Self.backoff * Self.backoff * Double(counts[word] ?? 0) / total
            }
            let channel = channels[word]!
            ranked.append(Candidate(word: word, score: channel.weight * probability,
                                    match: channel.match))
        }
        ranked.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            let lhs = counts[$0.word] ?? 0, rhs = counts[$1.word] ?? 0
            if lhs != rhs { return lhs > rhs }
            return $0.word < $1.word
        }
        return limit.map { Array(ranked.prefix($0)) } ?? ranked
    }

    /// Whether Space may silently commit `ranked`'s top candidate: it must be
    /// an exact spelling match that clearly beats every other exact candidate,
    /// so "tov" commits ទៅ (58,083 uses vs ទៅឯ's 3) but an evenly split
    /// spelling like "neak" (អ្នក / នាក់) waits for the user to pick. Fuzzy and
    /// prefix candidates don't compete: the user typed a real spelling and
    /// pressed space, so a commoner word one typo away (នៅ via "nov") is no
    /// reason to hold back. `ranked` must be the full ranking (`limit: nil`).
    static func isSafeAutoCommit(_ ranked: [Candidate]) -> Bool {
        guard let top = ranked.first, top.match == .exact else { return false }
        guard let rival = ranked.dropFirst().first(where: { $0.match == .exact }) else { return true }
        return top.score >= autoCommitMargin * rival.score
    }

    /// The most frequent words with a romanisation that strictly extends `typed`.
    private func prefixCompletions(of typed: String) -> [String] {
        guard !typed.isEmpty else { return [] }
        var low = 0, high = sortedRomans.count
        while low < high {
            let mid = (low + high) / 2
            if sortedRomans[mid] < typed { low = mid + 1 } else { high = mid }
        }
        var completions = Set<String>()
        var index = low
        while index < sortedRomans.count, sortedRomans[index].hasPrefix(typed) {
            let roman = sortedRomans[index]
            if roman != typed { completions.formUnion(romanToWords[roman] ?? []) }
            index += 1
        }
        // Most frequent first; ties alphabetical so the cut is deterministic.
        return completions
            .sorted { (counts[$0] ?? 0, $1) > (counts[$1] ?? 0, $0) }
            .prefix(Self.prefixCandidates)
            .map { $0 }
    }
}
