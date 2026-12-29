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

    /// Up to 10 Khmer corrections of `misspelling` from `tree`, best first.
    /// Latin languages are ranked by LatinRanker.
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
        for result in tree.search(Array(misspelling.unicodeScalars), tolerance: tolerance) {
            let word = result.word.lowercased()
            candidates.append((word, result.distance))
            keys.insert(word)
            keys.insert("\(tokenTwo) \(word)")
            keys.insert("\(tokenOne) \(tokenTwo) \(word)")
        }
        guard !candidates.isEmpty else { return [] }

        let counts = dictionary.counts(for: Array(keys), lang: lang)
        let triContext = counts[triContextKey] ?? 0
        let biContext = counts[tokenTwo] ?? 0
        let uniContext = counts["<s>"] ?? 0

        var scored: [(keyword: String, score: Double)] = []
        for candidate in candidates {
            let word = candidate.word
            let distance = candidate.distance
            // A flat weight: a Khmer subscript consonant alone is two scalar edits.
            let weight: Double = distance < 1 ? 1.0 : (distance <= 2 ? 0.95 : (distance <= 3 ? 0.6 : 0.5))

            var score = 0.0
            if distance == 0 {
                score = 1.0
            } else if let c = counts["\(tokenOne) \(tokenTwo) \(word)"], triContext > 0 {
                score = weight * Double(c) / Double(triContext)
            } else if let c = counts["\(tokenTwo) \(word)"], biContext > 0 {
                score = 0.4 * weight * Double(c) / Double(biContext)
            } else if let c = counts[word], uniContext > 0 {
                score = 0.4 * 0.4 * weight * Double(c) / Double(uniContext)
            }
            scored.append((specialCases[word].flatMap { $0.isEmpty ? nil : $0 } ?? word, score))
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

    /// Trigram count a one-slip alternative needs before it replaces a real
    /// word the context has never seen ("do you wang" → want, 1464).
    static let realWordMinCount = 50

    /// Uses a word needs in another enabled language's dictionary to be
    /// left alone as that language's word: English "one" (88 in French)
    /// must not become French "on" when French leads the sentence.
    static let wellKnownElsewhere = 100

    /// How many times commoner in the sentence's language a word must be to
    /// count as its own though well known elsewhere: the French counts hold
    /// some of every everyday English word (go 170 to English's 12,125),
    /// while words French uses as much (on, me, place, son) stay under 6.
    /// With French enabled, that takes the neural model from 83 to 98 of the
    /// 300 slips in tools/neural_lm/side_by_side (109 with English alone).
    static let ownWordLead = 10

    /// Whether a word used `count` times in another enabled language, and
    /// `leadCount` times in the sentence's, is left alone as the other's.
    static func belongsElsewhere(count: Int, leadCount: Int) -> Bool {
        count >= wellKnownElsewhere && leadCount < ownWordLead * count
    }

    /// Whether `previous word` is a pair one of the `others` knows (French on
    /// va), so `word` isn't replaced by `pick`, the sentence's language's:
    /// words of both languages before it (on, a) don't tell which it is in.
    /// Not when `lang` knows `previous pick` over `ownWordLead` times better
    /// (on tue, 18, for on the, 9,561). By the shipped counts, so a slip
    /// typed once doesn't defend itself.
    static func isPairElsewhere(dictionary: AkkharaDictionary, previous: String, word: String, pick: String,
                                lang: Int32, others: [Int32]) -> Bool {
        let typed = "\(previous) \(word)".lowercased(), picked = "\(previous) \(pick)".lowercased()
        let count = others.map {
            dictionary.counts(for: [typed], gram: 2, lang: $0, includingLearned: false)[typed] ?? 0
        }.max() ?? 0
        guard count > 0 else { return false }
        return dictionary.counts(for: [picked], gram: 2, lang: lang, includingLearned: false)[picked] ?? 0
            <= ownWordLead * count
    }

    /// The word one slip from the real word `word` that the words before
    /// strongly predict in the Latin language `lang`, when `word` never
    /// follows them — or nil to keep it. For uncommon words the spell checker
    /// accepts (wang, yo); never for a common one (an), nor one well known in
    /// one of the `others` (the enabled languages besides `lang`).
    /// An apostrophe or accent twin the words before call for `twinLead`
    /// times more than the word replaces it even where the word is seen
    /// (Ill be → I'll: 3,622 to 6 at a sentence start), as only it does when
    /// `twinsOnly` (the neural model judges the rest).
    static func realWordCorrection(dictionary: AkkharaDictionary, tree: BKTree, word: String,
                                   prevOne: String, prevTwo: String, lang: Int32 = AkkharaDictionary.langEnglish,
                                   others: [Int32] = [], specialCases: [String: String],
                                   twinsOnly: Bool = false) -> String? {
        let lower = word.lowercased()
        if others.contains(where: { (dictionary.counts(for: [lower], gram: 1, lang: $0)[lower] ?? 0) >= wellKnownElsewhere }) {
            return nil
        }
        let one = tokenize(prevOne, lang: lang), two = tokenize(prevTwo, lang: lang)
        let alternatives = Set(tree.search(Array(lower.unicodeScalars), tolerance: 1).map { $0.word.lowercased() })
            .union(adjacentSwaps(of: lower)).subtracting([lower])
        let keys = [lower, "\(two) \(lower)", "\(one) \(two) \(lower)"] + alternatives.map { "\(one) \(two) \($0)" }
        let counts = dictionary.counts(for: keys, lang: lang)
        // The user's own uses defend `word` but don't replace it: one use of
        // thank's would outweigh `realWordMinCount`, and then feed itself.
        let shipped = dictionary.counts(for: alternatives.map { "\(one) \(two) \($0)" }, lang: lang, includingLearned: false)
        // The tables keep only the top pairs and triples, so a missing one
        // means rare, not never: a common word (an, 11,628) is missing after
        // most contexts, and would be replaced (to buy an → a) all the time.
        guard (counts[lower] ?? 0) < TypingRules.commonEnglishCount else { return nil }
        let context = "\(one) \(two) ", plain = LatinRanker.plain(lower)
        let twins: [(String, Int)] = alternatives.filter { LatinRanker.plain($0) == plain }
            .compactMap { w in shipped[context + w].map { (w, $0) } }
        let floor = LatinRanker.twinLead * Double(max(counts[context + lower] ?? 0, 1))
        if let twin = twins.max(by: { $0.1 < $1.1 }), twin.1 >= realWordMinCount, Double(twin.1) >= floor {
            return specialCases[twin.0].flatMap { $0.isEmpty ? nil : $0 } ?? twin.0
        }
        guard !twinsOnly, counts["\(two) \(lower)"] == nil, counts["\(one) \(two) \(lower)"] == nil,
              let best = alternatives.compactMap({ w in shipped["\(one) \(two) \(w)"].map { (w, $0) } })
                .max(by: { $0.1 < $1.1 }),
              best.1 >= realWordMinCount
        else { return nil }
        return specialCases[best.0].flatMap { $0.isEmpty ? nil : $0 } ?? best.0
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
        if lang != AkkharaDictionary.langKhmer, LatinText.isLatinWord(word) { return word }
        return "<oth>"
    }

    /// First Khmer consonant/independent-vowel range (ក…ឳ), as in the Android check.
    static func isKhmer(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        return (0x1780...0x17B3).contains(scalar.value)
    }
}
