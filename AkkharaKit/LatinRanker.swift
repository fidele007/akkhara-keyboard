//
//  LatinRanker.swift
//  AkkharaKit
//
//  Ranks English and French spelling corrections as a noisy channel: how likely each
//  dictionary word is after the previous two words, times how likely the
//  typos that turn it into what was typed are. The context estimate is
//  stupid backoff over the bundled bi-/tri-gram counts, each normalised by
//  its own context's count; the typo estimate drops steeply per typo, so a
//  word one typo away beats a far more common word two typos away
//  ("sfill" → still, not will). Among equally close words, one the typed
//  word's length is preferred. A word that differs only in its accents
//  (etait → était, ca → ça) ranks above every real typo. With the taps
//  behind the typed word, a key read as another costs what the tap's
//  distance from that key makes it unlikely, as the system keyboard does.
//

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

enum LatinRanker {

    struct Candidate: Equatable {
        let word: String
        let score: Double
        /// Typos between the typed word and this one (Levenshtein.typoDistance).
        let typos: Int
    }

    /// Channel weight per typo: each extra typo makes a word 50× less likely.
    static let weightPerTypo = 0.02
    /// Channel weight per character the word is longer or shorter than
    /// what was typed. Mild: over ~550 synthetic typos of common words,
    /// 0.5 fixed wrong-key and swapped-letter typos more often and cost
    /// few missing-letter ones; 0.25 and below lost more than they won.
    static let weightPerLengthChange = 0.5
    /// Channel weight per letter a word adds to what was typed, when the typed
    /// text is the start of it (implem → implement): no typos, so it can beat
    /// a common word two typos away (simple). tools/latin_ngrams/prefix_bench.py:
    /// 0.7 put the intended word first for 62% of cut-off words, up from 39%
    /// at the typo penalty alone, and left typo fixes where they were.
    static let weightPerExtraLetter = 0.7
    /// Shortest typed text, and most added letters, read as a word cut off.
    static let minCompletionLength = 3
    static let maxExtraLetters = 6
    /// Floor of an accent- or apostrophe-only match's score. Every typo
    /// scores under `weightPerTypo` (0.02), and the typed word itself over 1.
    static let accentBand = 0.9
    /// How much likelier such a variant must be than the typed word, when
    /// that's a word too, to lead it: ça over ca, don't over dont. Low,
    /// because only words the spell checker rejects are auto-corrected, so
    /// real pairs (la / là, ou / où) never get this far.
    static let variantLead = 2.0

    /// Shipped uses that make a word a real one, not a misspelling the
    /// corpus happens to hold (dont 56, thats 31).
    static let realWordCount = 100

    /// Whether a twin of a word is noise in the corpus rather than a word
    /// meant by it: a hundred times rarer (u's 1 to us 8,247, thank's 1 to
    /// thanks 1,819), unlike dès (45 times), day's (52) or compté (36). By
    /// shipped counts, as one use learned from the user adds over a thousand.
    static func isNoiseTwin(count: Int, of typedCount: Int) -> Bool {
        typedCount >= 100 * max(count, 1)
    }

    /// Whether the words before call for `learned`, the user's pick for the
    /// real word `typed`, rather than `typed`: it follows them at least twice
    /// as often, by trigrams if either has one, else bigrams. With neither,
    /// no: "take form" isn't "take from" because from is commoner. The
    /// user's own uses count only for `typed`: those of `learned` may be this
    /// very correction, which would feed itself.
    static func sentencePrefers(_ learned: String, over typed: String, prevOne: String, prevTwo: String,
                                dictionary: AkkharaDictionary, lang: Int32) -> Bool {
        let one = CorrectionRanker.tokenize(prevOne, lang: lang).lowercased()
        let two = CorrectionRanker.tokenize(prevTwo, lang: lang).lowercased()
        let contexts = ["\(one) \(two) ", "\(two) "]
        let shipped = dictionary.counts(for: contexts.map { $0 + learned.lowercased() }, lang: lang, includingLearned: false)
        let counts = dictionary.counts(for: contexts.map { $0 + typed.lowercased() }, lang: lang)
        for context in contexts {
            let pick = shipped[context + learned.lowercased()], kept = counts[context + typed.lowercased()]
            if pick != nil || kept != nil { return (pick ?? 0) >= max(2 * (kept ?? 0), 1) }
        }
        return false
    }

    /// `word` without accents, case or apostrophes: what's left of it typed
    /// without the long-press or the symbols page.
    static func plain(_ word: String) -> String {
        LatinText.fold(word).replacingOccurrences(of: "'", with: "")
    }
    /// Adds the Latin `word` to `tree`, and its plain spelling pointing back
    /// at it, so a search from text typed bare reaches it within the
    /// tolerance: disent is three edits from didn't, two from didnt.
    static func add(_ word: String, to tree: BKTree) {
        tree.add(word, other: "")
        let bare = plain(word)
        if bare != word { tree.add(bare, other: word) }
    }

    /// How much better known than the typed word its twin must be for the
    /// word to read as a misspelling of it: dont is don't (589×), cant is
    /// can't (529×), while a real word with a rarer twin stays itself
    /// (shell / she'll, 7×; dads / dad's, 12×).
    static let twinLead = 20.0

    /// The word among `candidates` that `typed` is a misspelling of: its twin
    /// bar accents and apostrophes, known `twinLead` times better. Only a
    /// bare `typed` is judged this way — nothing a long press or the symbols
    /// page put there — so a typed possessive (hand's) is never "corrected"
    /// to its plural.
    static func misspelledTwin(of typed: String, among candidates: [String],
                               count: (String) -> Int) -> String? {
        let plainTyped = plain(typed)
        guard plainTyped == typed.lowercased() else { return nil }
        let floor = twinLead * Double(max(count(typed), 1))
        return candidates.first {
            $0.caseInsensitiveCompare(typed) != .orderedSame && plain($0) == plainTyped
                && Double(count($0)) >= floor
        }
    }

    /// How many times the runner-up's score auto-correction's pick must
    /// score, else the word is left for the bar. 1: a word no enabled
    /// language knows is always corrected to its best candidate, since the
    /// bar's first slot types it as is and a pick there is learned
    /// (AkkharaCorrector.keep). tools/neural_lm/bench_typo.py full=1
    /// coreml=1: 96.0% fixed, 3.8% wrong with the neural model, from
    /// 91.8% / 1.6% at 3×; 94.2% / 5.4% with the n-gram tables. The rivals
    /// a same-length pick must beat are still limited (sameLengthFirst).
    static let autocorrectMargin = 1.0

    /// The most typos auto-correction bridges: one for a two-letter word,
    /// whose neighbours two typos away run to hundreds (ot, fo), three for a
    /// word of nine letters or more (indivusally), which so few words sit
    /// that near, else two. tools/latin_ngrams/typo_bench.py: three from nine
    /// letters fixes 38% of three-slip long words, up from 12%, for about
    /// two points more wrong.
    static func autocorrectMaxTypos(for word: String) -> Int {
        switch word.unicodeScalars.count {
        case ...2: return 1
        case ...8: return 2
        default:   return 3
        }
    }

    /// Where each letter of the typed word was tapped, and the centres of the
    /// letter keys, in one coordinate space; `pitch` is the distance between
    /// neighbouring key centres.
    struct Taps {
        let points: [CGPoint]
        let centres: [Unicode.Scalar: CGPoint]
        let pitch: CGFloat
    }

    /// How far taps scatter around a key's centre, in key widths (the
    /// Gaussian's sigma). tools/latin_ngrams/tap_bench.py: 0.3 fixed 3.5 to
    /// 6 points more simulated typos than letters alone, with fewer wrong
    /// corrections, whether taps scattered 0.2, 0.3 or 0.4 key widths.
    static let tapSpread = 0.3

    /// How much likelier `word` makes the taps behind `typed` than `typed`
    /// itself does, in place of `weightPerTypo` per typo: the best
    /// alignment, where a tap read as another key costs its squared
    /// distance from that key over the typed one's, over 2 sigma² (at most
    /// one typo's cost), and a dropped, extra or swapped letter costs
    /// `weightPerTypo` as before.
    static func tapChannel(typed: [Unicode.Scalar], word: [Unicode.Scalar], taps: Taps) -> Double {
        let slip = -log(weightPerTypo)
        let sigma = tapSpread * Double(taps.pitch)
        func misread(_ i: Int, as letter: Unicode.Scalar) -> Double {
            let key = typed[i]
            if letter == key { return 0 }
            // A missing accent is one slip, as in Levenshtein.
            if LatinText.fold(String(letter)) == String(key) { return slip }
            guard let intended = taps.centres[letter], let hit = taps.centres[key] else { return 2 * slip }
            let tap = taps.points[i]
            func squared(_ c: CGPoint) -> Double { Double((tap.x - c.x) * (tap.x - c.x) + (tap.y - c.y) * (tap.y - c.y)) }
            // Never below zero: the key the tap hit explains it best. Never
            // above a slip: a tap aimed at the wrong key lands squarely on it
            // (thr for the), which tools/latin_ngrams/tap_bench.py --aimed
            // shows the bare Gaussian over-penalising.
            return min(slip, max(0, (squared(intended) - squared(hit)) / (2 * sigma * sigma)))
        }
        var table = Array(repeating: Array(repeating: Double.infinity, count: word.count + 1), count: typed.count + 1)
        table[0][0] = 0
        for i in 0...typed.count {
            for j in 0...word.count {
                var best = table[i][j]
                if i > 0 { best = min(best, table[i - 1][j] + slip) }
                if j > 0 { best = min(best, table[i][j - 1] + slip) }
                if i > 0, j > 0 { best = min(best, table[i - 1][j - 1] + misread(i - 1, as: word[j - 1])) }
                if i > 1, j > 1, typed[i - 1] == word[j - 2], typed[i - 2] == word[j - 1], typed[i - 1] != typed[i - 2] {
                    best = min(best, table[i - 2][j - 2] + slip)
                }
                table[i][j] = best
            }
        }
        return exp(-table[typed.count][word.count])
    }

    /// Stupid-backoff discount per dropped context word.
    static let backoff = 0.4
    /// Sentence-start token in the n-gram tables. Its unigram count is the
    /// unigram total.
    static let sentenceStart = "<s>"

    /// The n-gram keys `rank` needs counts for, given the candidate `words`
    /// and the context tokens (`prevTwo` the nearer one).
    static func keys(for words: [String], prevOne: String, prevTwo: String) -> [String] {
        var keys = [sentenceStart, prevTwo, "\(prevOne) \(prevTwo)"]
        for word in words {
            keys += [word, "\(prevTwo) \(word)", "\(prevOne) \(prevTwo) \(word)"]
        }
        return keys
    }

    /// `words` (lowercased dictionary words near the lowercased `typed`),
    /// best first. `counts` holds the stored counts of `keys(for:...)`.
    /// The typed word itself, when it's a dictionary word, always leads.
    /// `taps`, one per scalar of `typed`, weigh each word's typos by where
    /// the keys were hit (`tapChannel`). `fit` holds P(word | sentence) from
    /// the neural model, used in place of the n-gram estimate for the words
    /// it has. `noise`, twins of `typed` hardly anyone writes (U's for us),
    /// rank as typos.
    static func rank(_ typed: String, words: [String], prevOne: String, prevTwo: String,
                     counts: [String: Int], taps: Taps? = nil, fit: [String: Double] = [:],
                     noise: Set<String> = []) -> [Candidate] {
        let typedScalars = Array(typed.unicodeScalars)
        let taps = taps.flatMap { $0.points.count == typedScalars.count ? $0 : nil }
        let plainTyped = plain(typed)
        func probability(of word: String) -> Double {
            fit[word] ?? self.probability(of: word, prevOne: prevOne, prevTwo: prevTwo, counts: counts)
        }
        let typedProbability = words.contains(typed) ? probability(of: typed) : nil
        return words.map { word -> Candidate in
            let probability = probability(of: word)
            if word == typed { return Candidate(word: word, score: 1 + probability, typos: 0) }
            if noise.contains(word) { return Candidate(word: word, score: weightPerTypo * probability, typos: 1) }
            // Only accents or an apostrophe differ (etait → était, ca → ça,
            // dont → don't): no typo at all. When the typed text is a word
            // too, above every typo, and above the typed word when that's a
            // far rarer spelling the corpus happens to hold (ca, dont),
            // ordered by context.
            if plain(word) == plainTyped {
                // Typed text no language knows: the variant competes on its
                // use, at no typo, so a spelling the corpus saw once (we'r)
                // loses to a common word one typo away (were).
                guard let typedProbability else { return Candidate(word: word, score: probability, typos: 0) }
                let leads = probability >= variantLead * typedProbability
                let score = leads ? 1 + probability : accentBand + (1 - accentBand) * 0.99 * probability
                return Candidate(word: word, score: score, typos: 0)
            }
            // Typed bare, the word's apostrophe and accents are no typos
            // either: disent is two from didn't (didnt), not three.
            let wordScalars = Array((plainTyped == typed ? plain(word) : word).unicodeScalars)
            let typos = Levenshtein.typoDistance(typedScalars, wordScalars)
            let lengthChange = abs(wordScalars.count - typedScalars.count)
            let channel = taps.map { tapChannel(typed: typedScalars, word: wordScalars, taps: $0) }
                ?? pow(weightPerTypo, Double(typos))
            let score = channel * pow(weightPerLengthChange, Double(lengthChange)) * probability
            // The typed text is the start of the word: it may just be unfinished.
            if typedScalars.count >= minCompletionLength, lengthChange <= maxExtraLetters,
               word.hasPrefix(typed) {
                let completion = pow(weightPerExtraLetter, Double(lengthChange)) * probability
                if completion > score { return Candidate(word: word, score: completion, typos: 0) }
            }
            return Candidate(word: word, score: score, typos: typos)
        }
        // Ties alphabetical, so the order is deterministic.
        .sorted { ($0.score, $1.word) > ($1.score, $0.word) }
    }

    /// English phrases written wrong in a way no typo model reaches, by how
    /// they're typed: dayoffs is days off, not layoffs.
    private static let misspelledPhrases = [
        "dayoff": "day off", "dayoffs": "days off", "day offs": "days off",
    ]

    /// The phrase `typed` (one word or two) is a known misspelling of, with
    /// its sentence capital.
    static func phrase(for typed: String) -> String? {
        guard let phrase = misspelledPhrases[typed.lowercased()] else { return nil }
        return typed.first?.isUppercase == true ? phrase.prefix(1).uppercased() + phrase.dropFirst() : phrase
    }

    /// Bigram count a split needs to count as two words typed without the
    /// space (thisis → this is). The bundled bigrams are only the commonest
    /// 30k, so a hit is real evidence.
    static let minSplitCount = 50

    /// The two-word readings "left right" of the lowercase `word`: halves of
    /// two letters or more, or the single letters a and i (first only, in three letters).
    static func splits(of word: String) -> [String] {
        let letters = Array(word)
        guard letters.count >= 3 else { return [] }
        return (1..<letters.count).compactMap { i in
            let left = String(letters[..<i]), right = String(letters[i...])
            let ok = { (half: String) in half.count >= 2 || half == "a" || half == "i" }
            // In three letters a trailing a or i (mea → me a) is likelier a typo.
            return ok(left) && ok(right) && (letters.count > 3 || right.count == 2) ? "\(left) \(right)" : nil
        }
    }

    /// The commonest split of `word` that `bigramCounts` (counts of
    /// `splits(of:)`) holds at least `minSplitCount` times.
    static func bestSplit(of word: String, bigramCounts: [String: Int]) -> String? {
        bigramCounts.filter { $0.value >= minSplitCount }
            .max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
    }

    /// Whether a split of `typed` used `splitCount` times as a bigram beats
    /// `pick`, `pickTypos` typos from it and used `pickCount` times: any
    /// pick two typos away or more (thisis → this is), and one typo away
    /// unless `typed` begins the pick, which a dropped last letter or an
    /// unfinished word explains as well as a missing space; then the
    /// commoner wins (awar: aware 300 beats a war 87).
    static func splitBeats(typed: String, splitCount: Int, pick: String?, pickCount: Int, pickTypos: Int) -> Bool {
        guard pickTypos >= 1 else { return false }
        guard pickTypos == 1, let pick, pick.lowercased().hasPrefix(typed.lowercased()) else { return true }
        return splitCount > pickCount
    }

    /// Shortest word, and fewest uses of each half, for a split on unigrams
    /// alone: no common bigram, but two common words. Over one-slip typos of
    /// the 8,000 commonest words this reads 0.5% as a split (they keep their
    /// typo fix, see AkkharaCorrector) and finds 81% of pairs the bigrams lack.
    static let minUnigramSplitLength = 8
    static let minHalfCount = 200

    /// The split of `word` into two words each used `minHalfCount` times
    /// (`unigramCounts`, of the halves of `splits(of:)`), the likeliest by
    /// the product of their counts.
    static func bestUnigramSplit(of word: String, unigramCounts: [String: Int]) -> String? {
        guard word.count >= minUnigramSplitLength else { return nil }
        return splits(of: word).compactMap { split -> (String, Int)? in
            let halves = split.split(separator: " ").map(String.init)
            guard let left = unigramCounts[halves[0]], let right = unigramCounts[halves[1]],
                  left >= minHalfCount, right >= minHalfCount else { return nil }
            return (split, left * right)
        }.max { ($0.1, $1.0) < ($1.1, $0.0) }?.0
    }

    /// The lowercase `left` and `right` as one word, the inverse of a split
    /// (th is → this): when that word, of three letters or more, is used
    /// `minHalfCount` times (`unigramCounts`, of the joined word).
    static func join(_ left: String, _ right: String, unigramCounts: [String: Int]) -> String? {
        let joined = left + right
        return joined.count >= 3 && (unigramCounts[joined] ?? 0) >= minHalfCount ? joined : nil
    }

    /// Letters on the keys next to the space bar, which a space may have
    /// replaced (co e → come).
    static let spaceNeighbours: [Character] = ["c", "v", "b", "n", "m"]

    /// Uses a word filled from a space needs, and how many times its
    /// likeliest rival's it needs (sa e, same or sane, is left alone). Over the 5,000
    /// commonest words, 50 brings back 98% (100: 81%, 200: 43%), and two
    /// words meant apart, one slipped, join 0.01% of the time at any bar:
    /// LatinRankerTests.testSpaceForALetterFillsAndFalsePositives.
    static let minFillCount = 50
    static let fillLead = 10

    /// The lowercase `left` and `right` as one word with the space between
    /// them read as one of `spaceNeighbours` (co e → come): the commonest
    /// such word (`unigramCounts`, of `fills(_:_:)`), when used `minFillCount`
    /// times and `fillLead` times as often as the next.
    static func fill(_ left: String, _ right: String, unigramCounts: [String: Int]) -> String? {
        let ranked = fills(left, right).map { ($0, unigramCounts[$0] ?? 0) }.sorted { $0.1 > $1.1 }
        guard let best = ranked.first, best.1 >= minFillCount, best.1 >= fillLead * ranked[1].1 else { return nil }
        return best.0
    }

    /// `left` and `right` joined by each of `spaceNeighbours`.
    static func fills(_ left: String, _ right: String) -> [String] {
        spaceNeighbours.map { left + String($0) + right }
    }

    /// P(word | prevOne prevTwo), by stupid backoff: the trigram's share of
    /// its context, else the bigram's (discounted), else the unigram's
    /// (discounted twice).
    static func probability(of word: String, prevOne: String, prevTwo: String,
                            counts: [String: Int]) -> Double {
        if let count = counts["\(prevOne) \(prevTwo) \(word)"],
           let context = counts["\(prevOne) \(prevTwo)"], context > 0 {
            return Double(count) / Double(context)
        }
        if let count = counts["\(prevTwo) \(word)"], let context = counts[prevTwo], context > 0 {
            return backoff * Double(count) / Double(context)
        }
        guard let count = counts[word], let total = counts[sentenceStart], total > 0 else { return 0 }
        return backoff * backoff * Double(count) / Double(total)
    }

    /// `ranked` with the words of `typedLength` letters that are fewer
    /// typos away than its top pick moved ahead of it, in order: a word
    /// typed with a letter count most likely keeps it, so tesy is test
    /// (1 typo), not try (2), however much likelier the sentence makes try.
    /// Only fewer typos: at as many, a dropped letter (tst → test) would
    /// lose to a same-length word (tat). With the margin over only the
    /// rivals as near as it (corrections), tools/neural_lm/bench_typo.py
    /// full=1 coreml=1 fixes 91.8% with 1.6% wrong, from 91.5% / 1.7%, and
    /// the n-gram tables 89.5% / 1.9%, from 88.9% / 2.3%. Only when the top
    /// pick changes the length: one that keeps it stays first, however many
    /// typos (thq is the, two typos, not tha, one; kon is job, not mon).
    /// tools/latin_ngrams/typo_bench.py --cases 600, strict-sure-off: English
    /// 78.6% fixed, 11.4% wrong, from 76.4% / 12.8%; French 80.5% / 13.2%,
    /// from 79.6% / 13.6%.
    static func sameLengthFirst(_ ranked: [Candidate], typedLength: Int) -> [Candidate] {
        guard let top = ranked.first, top.score < 1, top.word.unicodeScalars.count != typedLength else { return ranked }
        let first = ranked.filter {
            $0.word.unicodeScalars.count == typedLength && $0.typos < top.typos && $0.score > 0
        }
        return first + ranked.filter { candidate in !first.contains { $0.word == candidate.word } }
    }

    /// Words of the Latin language `lang` near the lowercased `misspelling`
    /// (within the tree's `tolerance`, and at most `maxTypos` typos when
    /// given), best first, in the dictionary's capitalisation or capitalised
    /// at a sentence start. At most 10. With a `margin`, a pick that doesn't
    /// beat the runner-up by that factor gives just `misspelling`: not sure
    /// enough to replace it. `fit` gives the neural model's P(word | sentence)
    /// for the candidates it knows (`rank`).
    static func corrections(dictionary: AkkharaDictionary, tree: BKTree, misspelling: String,
                            lang: Int32, tolerance: Int, maxTypos: Int? = nil, margin: Double? = nil,
                            prevOne: String, prevTwo: String, isStartSentence: Bool,
                            specialCases: [String: String], taps: Taps? = nil,
                            fit: (([String]) -> [String: Double])? = nil) -> [String] {
        // The Latin tables are lowercase ("i am", not "I am").
        let one = CorrectionRanker.tokenize(prevOne, lang: lang).lowercased()
        let two = CorrectionRanker.tokenize(prevTwo, lang: lang).lowercased()
        // Swapped letters are one typo, but the tree counts them as two
        // edits, so short words (ot → to) need them added to its results.
        let swaps = CorrectionRanker.adjacentSwaps(of: misspelling)
        // A plain spelling's node stands for its words too (`add`).
        var found = swaps
        for result in tree.search(Array(misspelling.unicodeScalars), tolerance: tolerance) {
            found.insert(result.word.lowercased())
            for word in result.other.split(separator: "_") { found.insert(word.lowercased()) }
        }
        // Words the user taught by using them, which the tree doesn't hold.
        // ponytail: a scan of every learned word per lookup (at most
        // PersonalNgrams.maxEntries); index them if it shows in a profile.
        if let learned = dictionary.personal(for: lang)?.wordCounts().keys {
            let typed = Array(misspelling.lowercased().unicodeScalars)
            found.formUnion(learned.filter {
                abs($0.unicodeScalars.count - typed.count) <= tolerance
                    && Levenshtein.distance(typed, Array($0.unicodeScalars)) <= tolerance
            })
        }
        // Words the typed text starts, which the tree misses past its tolerance.
        if misspelling.unicodeScalars.count >= minCompletionLength {
            found.formUnion(dictionary.completions(prefix: misspelling, prevOne: one, prevTwo: two,
                                                   lang: lang, limit: 8).map { $0.lowercased() })
        }
        var words = Array(found)
        let counts = dictionary.counts(for: keys(for: words, prevOne: one, prevTwo: two), lang: lang)
        // Swaps and plain spellings that aren't words themselves.
        words.removeAll { counts[$0] == nil }
        guard !words.isEmpty else { return [] }
        let bare = plain(misspelling), twins = words.filter { $0 != misspelling && plain($0) == bare }
        let shipped = twins.isEmpty ? [:] : dictionary.counts(for: twins + [misspelling], gram: 1, lang: lang,
                                                              includingLearned: false)
        let noise = Set(twins.filter { isNoiseTwin(count: shipped[$0] ?? 0, of: shipped[misspelling] ?? 0) })
        var ranked = rank(misspelling, words: words, prevOne: one, prevTwo: two, counts: counts, taps: taps,
                          fit: fit?(words) ?? [:], noise: noise)
            .filter { candidate in maxTypos.map { candidate.typos <= $0 } ?? true }
        let promoted = sameLengthFirst(ranked, typedLength: misspelling.unicodeScalars.count)
        // A word moved ahead must beat only the rivals no more typos away
        // than itself (test over rest, not over try).
        let rivals = promoted.first?.word == ranked.first?.word ? Array(promoted.dropFirst())
            : promoted.dropFirst().filter { $0.typos <= promoted[0].typos }
        ranked = promoted
        // The typed word and its leading variants score over 1: always sure.
        if let margin, let runnerUp = rivals.first, ranked[0].score < 1, ranked[0].score < margin * runnerUp.score {
            return [misspelling]
        }
        var seen = Set<String>()
        var output: [String] = []
        for candidate in ranked {
            var keyword = candidate.word
            if let special = specialCases[keyword], !special.isEmpty {
                keyword = special
            } else if isStartSentence {
                keyword = keyword.prefix(1).uppercased() + keyword.dropFirst()
            }
            if seen.insert(keyword.lowercased()).inserted { output.append(keyword) }
            if output.count >= 10 { break }
        }
        return output
    }
}
