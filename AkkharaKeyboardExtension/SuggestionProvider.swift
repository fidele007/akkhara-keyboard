//
//  SuggestionProvider.swift
//  AkkharaKeyboardExtension
//
//  Coordinates candidate sources for the suggestion bar, all on-device:
//    - AkkharaCorrector: fuzzy spelling correction (BK-tree + context ranking)
//    - AkkharaDictionary: prefix completion and next-word prediction
//    - UITextChecker / UILexicon: English augmentation and personal shortcuts
//

import UIKit

final class SuggestionProvider {

    private let checker = UITextChecker()
    private let corrector = AkkharaCorrector.shared
    private var dictionary: AkkharaDictionary? { corrector.dictionary }

    /// The personal lexicon (shortcuts, contact names) provided by the host.
    var lexicon: UILexicon?

    private static let khmerCheckerSupported: Bool =
        UITextChecker.availableLanguages.contains { $0.hasPrefix("km") }

    /// UITextChecker's English: US when installed, else any English the
    /// device has (en_GB, en_AU…), nil when it has none.
    private static let englishChecker: String? = {
        let languages = UITextChecker.availableLanguages
        return languages.contains("en_US") ? "en_US" : languages.first { $0.hasPrefix("en") }
    }()

    /// Candidates for the word currently being composed: fuzzy corrections of the
    /// (possibly misspelled) word first, then prefix completions to fill in.
    /// `isCancelled` is polled between the expensive stages so a request
    /// superseded by a newer keystroke stops burning CPU mid-pipeline.
    func completions(for word: String, language: KeyboardLanguage,
                     prevOne: String, prevTwo: String, isStartSentence: Bool,
                     isCancelled: () -> Bool = { false }) -> [String] {
        guard !word.isEmpty else { return [] }
        var results: [String] = []

        // 1. Personal lexicon matches (user shortcuts / names).
        if let lexicon {
            let lower = word.lowercased()
            for entry in lexicon.entries
            where entry.userInput.lowercased().hasPrefix(lower) && !entry.documentText.isEmpty {
                results.append(entry.documentText)
            }
        }
        // Words the user kept over an auto-correction.
        results.append(contentsOf: corrector.keptCompletions(prefix: word))

        // 2+3. Prefix completions interleaved with fuzzy corrections. The typed
        // word is often an exact prefix of the intended word (សួស្ដ → សួស្ដី),
        // and rare words lose the count-based correction ranking — so
        // completions must share the top bar slots rather than being appended
        // after up to 10 corrections (which starved them entirely).
        let corrections = corrector.correct(word: word, language: language,
                                            prevOne: prevOne, prevTwo: prevTwo,
                                            isStartSentence: isStartSentence,
                                            isCancelled: isCancelled)
        if isCancelled() { return [] }
        let langCode = (language == .khmer) ? AkkharaDictionary.langKhmer : AkkharaDictionary.langEnglish
        var prefixCompletions: [String] = []
        if langCode == AkkharaDictionary.langKhmer || SharedStore.englishCorrectionEnabled {
            prefixCompletions = dictionary?.completions(prefix: word, prevOne: prevOne, prevTwo: prevTwo,
                                                        lang: langCode, limit: 8) ?? []
        }
        // Roman→Khmer, when on, leads the Latin bar: its candidates come two
        // at a time ahead of the English completions and corrections, rather
        // than behind an English completion. A sentence already kept in Latin
        // leaves English leading (AkkharaCorrector.correct).
        if SharedStore.romanCorrectionEnabled, !KeyboardViewController.containsKhmer(word),
           !TypingRules.isLatinContext(previous: [prevOne, prevTwo]) {
            let roman = corrections.filter { KeyboardViewController.containsKhmer($0) }
            let english = corrections.filter { !KeyboardViewController.containsKhmer($0) }
            results.append(contentsOf: interleave(roman, interleave(prefixCompletions, english), taking: 2))
        } else {
            results.append(contentsOf: interleave(prefixCompletions, corrections))
        }

        // 4. For English, augment with system dictionary completions + guesses.
        let checkerEnabled = (language == .english)
            ? SharedStore.englishCorrectionEnabled
            : Self.khmerCheckerSupported
        if checkerEnabled && !isCancelled(), let langId = (language == .english) ? Self.englishChecker : "km" {
            let ns = word as NSString
            let fullRange = NSRange(location: 0, length: ns.length)
            if let completions = checker.completions(forPartialWordRange: fullRange, in: word, language: langId) {
                results.append(contentsOf: completions)
            }
            let misspelled = checker.rangeOfMisspelledWord(in: word, range: fullRange,
                                                           startingAt: 0, wrap: false, language: langId)
            if misspelled.location != NSNotFound,
               let guesses = checker.guesses(forWordRange: misspelled, in: word, language: langId) {
                results.append(contentsOf: guesses)
            }
        }

        return dedupe(results, excluding: word, limit: 6)
    }

    /// iOS-style auto-correction for the English word `word`, or nil to leave
    /// it as typed: the user's text replacements first (omw → On my way!),
    /// then, for a word UITextChecker flags as misspelled, the dictionary's
    /// best correction in context (prevOne, prevTwo — "you tbjnk" → think,
    /// which the checker has no guess for), else the checker's top guess.
    /// Words that may be roman Khmer are left alone, since the Latin layout
    /// types those too, and so are words the user kept over an earlier
    /// correction. Without a system English checker, a word counts as
    /// misspelled when the bundled dictionary doesn't know it.
    /// ponytail: trusts the top candidate; add a confidence margin
    /// (e.g. n-gram counts) if it corrects too eagerly.
    func autocorrection(for word: String, prevOne: String, prevTwo: String) -> String? {
        if let replacement = lexicon?.entries.first(where: {
            $0.userInput.caseInsensitiveCompare(word) == .orderedSame
        })?.documentText, replacement != word {
            return replacement
        }
        if word == "i" { return "I" }
        // Letters only, and not an all-caps acronym.
        guard word.count > 1, word.allSatisfy({ $0.isLetter || $0 == "'" }),
              word != word.uppercased(),
              !corrector.isKept(word), !UITextChecker.hasLearnedWord(word),
              !corrector.mayBeRoman(word) || corrector.isEnglishContext(prevOne: prevOne, prevTwo: prevTwo)
        else { return nil }
        let range = NSRange(location: 0, length: (word as NSString).length)
        let flagged = Self.englishChecker.map {
            checker.rangeOfMisspelledWord(in: word, range: range, startingAt: 0,
                                          wrap: false, language: $0).location != NSNotFound
        }
        guard flagged != false else { return nil }
        let corrections = corrector.englishCorrections(word: word, prevOne: prevOne, prevTwo: prevTwo,
                                                       isStartSentence: false)
        // A word the dictionary knows leads its own corrections, so it's
        // left alone, bar its capitalisation (aaron → Aaron).
        guard var guess = corrections.first
                ?? Self.englishChecker.flatMap({ checker.guesses(forWordRange: range, in: word, language: $0)?.first })
        else { return nil }
        // Keep a capitalised first letter (sentence start, names).
        if word.first?.isUppercase == true, guess.first?.isLowercase == true {
            guess = guess.prefix(1).uppercased() + guess.dropFirst()
        }
        return guess == word ? nil : guess
    }

    /// Next-word predictions given the preceding context (used when no word is
    /// currently being typed, e.g. right after a space).
    func nextWords(prevOne: String, prevTwo: String, lang: Int32? = nil) -> [String] {
        let words = dictionary?.nextWords(prevOne: prevOne, prevTwo: prevTwo, lang: lang, limit: 6) ?? []
        return dedupe(words, excluding: nil, limit: 6)
    }

    // MARK: - Helpers

    /// Alternate runs of `count` items from both lists (a first), preserving
    /// each list's order.
    private func interleave(_ a: [String], _ b: [String], taking count: Int = 1) -> [String] {
        var output: [String] = []
        var i = 0, j = 0
        while i < a.count || j < b.count {
            output.append(contentsOf: a[i..<min(i + count, a.count)]); i = min(i + count, a.count)
            output.append(contentsOf: b[j..<min(j + count, b.count)]); j = min(j + count, b.count)
        }
        return output
    }

    private func dedupe(_ candidates: [String], excluding word: String?, limit: Int) -> [String] {
        var seen = Set<String>()
        var output: [String] = []
        for candidate in candidates where !candidate.isEmpty && candidate != word {
            if seen.insert(candidate).inserted {
                output.append(candidate)
            }
            if output.count >= limit { break }
        }
        return output
    }
}
