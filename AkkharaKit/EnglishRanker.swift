//
//  EnglishRanker.swift
//  AkkharaKit
//
//  Ranks English spelling corrections as a noisy channel: how likely each
//  dictionary word is after the previous two words, times how likely the
//  typos that turn it into what was typed are. The context estimate is
//  stupid backoff over the bundled bi-/tri-gram counts, each normalised by
//  its own context's count; the typo estimate drops steeply per typo, so a
//  word one typo away beats a far more common word two typos away
//  ("sfill" → still, not will). Among equally close words, one the typed
//  word's length is preferred.
//

import Foundation

enum EnglishRanker {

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
    static func rank(_ typed: String, words: [String], prevOne: String, prevTwo: String,
                     counts: [String: Int]) -> [Candidate] {
        let typedScalars = Array(typed.unicodeScalars)
        return words.map { word -> Candidate in
            let typos = Levenshtein.typoDistance(typedScalars, Array(word.unicodeScalars))
            let probability = self.probability(of: word, prevOne: prevOne, prevTwo: prevTwo, counts: counts)
            let lengthChange = abs(word.unicodeScalars.count - typedScalars.count)
            let score = typos == 0 ? 1 + probability
                : pow(weightPerTypo, Double(typos)) * pow(weightPerLengthChange, Double(lengthChange)) * probability
            return Candidate(word: word, score: score, typos: typos)
        }
        // Ties alphabetical, so the order is deterministic.
        .sorted { ($0.score, $1.word) > ($1.score, $0.word) }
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
}
