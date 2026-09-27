//
//  CorrectionRanker.swift
//  AkkharaKit
//
//  Ranks fuzzy spelling candidates by the words before them, with a stupid
//  backoff over the n-gram tables: P(w | one two), else 0.4·P(w | two), else
//  0.16·P(w). Each tier is normalised by the count of its own context
//  ("<s> do you" / "<s> do"), so a seen trigram outranks a merely common word.
//

import Foundation

enum CorrectionRanker {

    /// Up to 10 corrections of `misspelling` from `tree`, best first.
    static func rank(dictionary: AkkharaDictionary, tree: BKTree,
                     misspelling: String, lang: Int32, tolerance: Int,
                     prevOne: String, prevTwo: String, isStartSentence: Bool,
                     specialCases: [String: String]) -> [String] {
        let tokenOne = tokenize(prevOne, lang: lang)
        let tokenTwo = tokenize(prevTwo, lang: lang)
        let triContextKey = "\(tokenOne) \(tokenTwo)"

        // Gather fuzzy candidates and every key we need counts for.
        var candidates: [(word: String, distance: Int)] = []
        var keys: Set<String> = ["<s>", triContextKey, tokenTwo]
        var found = tree.search(Array(misspelling.unicodeScalars), tolerance: tolerance)
            .map { (word: $0.word.lowercased(), distance: $0.distance) }
        // English swapped letters (thsi → this, ot → to) are one slip, not the
        // two edits the tree counts. Added here rather than in Levenshtein,
        // which the Khmer trees share and whose BK-tree needs a true metric.
        let swaps = lang == AkkharaDictionary.langEnglish ? adjacentSwaps(of: misspelling) : []
        found.removeAll { swaps.contains($0.word) }
        found += swaps.map { ($0, 1) }
        for candidate in found {
            candidates.append(candidate)
            keys.insert(candidate.word)
            keys.insert("\(tokenTwo) \(candidate.word)")
            keys.insert("\(tokenOne) \(tokenTwo) \(candidate.word)")
        }
        guard !candidates.isEmpty else { return [] }

        let counts = dictionary.counts(for: Array(keys), lang: lang)
        // Swaps aren't checked against the dictionary until now.
        candidates.removeAll { swaps.contains($0.word) && counts[$0.word] == nil }
        let triContext = counts[triContextKey] ?? 0
        let biContext = counts[tokenTwo] ?? 0
        let uniContext = counts["<s>"] ?? 0

        var scored: [(keyword: String, score: Double)] = []
        for candidate in candidates {
            let word = candidate.word
            let distance = candidate.distance
            // English: each edit is ~10× less likely, so "thsi" is "this" (one
            // swap) though "the" (two edits) is 6× commoner. Khmer keeps a flat
            // weight: a subscript consonant alone is two scalar edits.
            let weight: Double = lang == AkkharaDictionary.langEnglish
                ? [1.0, 0.95, 0.1, 0.01][min(distance, 3)]
                : (distance < 1 ? 1.0 : (distance <= 2 ? 0.95 : (distance <= 3 ? 0.6 : 0.5)))

            var score = 0.0
            // A dropped apostrophe (dont, im) is as good as an exact match.
            if distance == 0 || (word.contains("'") && word.replacingOccurrences(of: "'", with: "") == misspelling) {
                score = 1.0
            } else if let c = counts["\(tokenOne) \(tokenTwo) \(word)"], triContext > 0 {
                score = weight * Double(c) / Double(triContext)
            } else if let c = counts["\(tokenTwo) \(word)"], biContext > 0 {
                score = 0.4 * weight * Double(c) / Double(biContext)
            } else if let c = counts[word], uniContext > 0 {
                score = 0.4 * 0.4 * weight * Double(c) / Double(uniContext)
            }

            var keyword = word
            if let special = specialCases[word], !special.isEmpty {
                keyword = special
            } else if lang == AkkharaDictionary.langEnglish && isStartSentence {
                keyword = word.prefix(1).uppercased() + word.dropFirst()
            }
            scored.append((keyword, score))
        }

        scored.sort { $0.score > $1.score }

        var seen = Set<String>()
        var output: [String] = []
        for item in scored where seen.insert(item.keyword.lowercased()).inserted {
            output.append(item.keyword)
            if output.count >= 10 { break }
        }
        return output
    }

    /// `word` with each pair of neighbouring letters swapped, minus `word` itself.
    static func adjacentSwaps(of word: String) -> Set<String> {
        let letters = Array(word)
        guard letters.count > 1 else { return [] }
        var swaps = Set<String>()
        for i in 0..<letters.count - 1 where letters[i] != letters[i + 1] {
            var swapped = letters
            swapped.swapAt(i, i + 1)
            swaps.insert(String(swapped))
        }
        return swaps
    }

    /// Matches the Android sentence-context tokens used to build n-gram keys.
    static func tokenize(_ word: String, lang: Int32) -> String {
        if word.isEmpty { return "<oth>" }
        if word == "<s>" || word == "<s> <s>" { return word }
        guard let first = word.first else { return "<oth>" }
        if first.isNumber || ("០"..."៩").contains(first) { return "<num>" }
        if isKhmer(first) && lang == AkkharaDictionary.langKhmer { return word }
        if ("a"..."z").contains(first) || ("A"..."Z").contains(first),
           lang == AkkharaDictionary.langEnglish { return word }
        return "<oth>"
    }

    /// First Khmer consonant/independent-vowel range (ក…ឳ), as in the Android check.
    static func isKhmer(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        return (0x1780...0x17B3).contains(scalar.value)
    }
}
