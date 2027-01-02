//
//  SuggestionProvider.swift
//  AkkharaKeyboardExtension
//
//  Coordinates candidate sources for the suggestion bar, all on-device:
//    - AkkharaCorrector: fuzzy spelling correction (BK-tree + context ranking)
//    - AkkharaDictionary: prefix completion and next-word prediction
//    - UITextChecker / UILexicon: Latin-language augmentation and personal shortcuts
//

#if canImport(UIKit)
import UIKit
#else
import Foundation
#endif
#if canImport(os)
import os
#endif

final class SuggestionProvider {

    private let checker = UITextChecker()
    private let corrector = AkkharaCorrector.shared
    private var dictionary: AkkharaDictionary? { corrector.dictionary }

    /// The personal lexicon (shortcuts, contact names) provided by the host.
    var lexicon: UILexicon?

    private static let khmerCheckerSupported: Bool =
        UITextChecker.availableLanguages.contains { $0.hasPrefix("km") }

    /// UITextChecker's identifier for each Latin language it can check: the
    /// main region when installed (en_US), else any region the device has
    /// (en_GB, fr_CA…). A language it can't check is judged by the
    /// dictionary alone.
    private static let checkerLanguages: [LatinLanguage: String] = {
        let available = UITextChecker.availableLanguages
        var out: [LatinLanguage: String] = [:]
        for language in LatinLanguage.allCases {
            out[language] = available.first { $0 == language.checkerLocale }
                ?? available.first { $0.hasPrefix(language.rawValue) }
        }
        return out
    }()

    /// The Latin language the words before the cursor were last seen to be
    /// written in. It leads a new sentence, which has no words to go by, so a
    /// French writer stays in French. Suggestion queue only.
    private var lastLanguage: LatinLanguage?

    /// The enabled Latin languages, the one the sentence is written in first
    /// (else the last one seen, else the user's order).
    func latinLanguages(prevOne: String, prevTwo: String) -> [LatinLanguage] {
        let enabled = SharedStore.latinLanguages
        guard enabled.count > 1 else { return enabled }
        if let current = corrector.contextLanguage(prevOne: prevOne, prevTwo: prevTwo, enabled: enabled, preferring: lastLanguage) {
            lastLanguage = current
        }
        return LatinLanguage.ordered(enabled, leading: lastLanguage)
    }

    /// Whether the Latin `word` is a word of none of the enabled languages
    /// (tesy), judged as `autocorrection` judges it after `prevOne prevTwo`.
    func isMisspelled(_ word: String, prevOne: String, prevTwo: String) -> Bool {
        let languages = latinLanguages(prevOne: prevOne, prevTwo: prevTwo)
        return !languages.isEmpty && !languages.contains { isValid(word, in: $0, isLead: $0 == languages.first) }
    }

    /// Whether `word` is a word of `language`: its spell checker accepts it,
    /// or, without one, its dictionary has it. Spell checkers accept a lot
    /// (French tjr for toujours, English heres), so beyond the checker:
    /// - in a language other than the sentence's (`isLead` false), the
    ///   dictionary must know the word well, or "because of tjr" would be
    ///   left alone as French;
    /// - in the sentence's language, a word the dictionary barely knows next
    ///   to its apostrophe or accent twin (dont 56 / don't 32971, heres 0 /
    ///   here's 828) is a misspelling of the twin — the corpus holds a few
    ///   of every dropped apostrophe, so merely being in it means nothing.
    ///   bonjour in English has no twin, so it stays.
    private func isValid(_ word: String, in language: LatinLanguage, isLead: Bool) -> Bool {
        let count = corrector.count(of: word, in: language)
        guard let id = Self.checkerLanguages[language] else { return count > 0 }
        let range = NSRange(location: 0, length: (word as NSString).length)
        guard checker.rangeOfMisspelledWord(in: word, range: range, startingAt: 0,
                                            wrap: false, language: id).location == NSNotFound
        else { return false }
        if count >= Self.wellKnownCount { return true }
        guard isLead else { return false }
        return LatinRanker.misspelledTwin(
            of: word,
            among: corrector.latinCorrections(word: word, language: language, prevOne: "<s>", prevTwo: "<s>",
                                              isStartSentence: false),
            // By the shipped counts for the twin: using it once (we'd) mustn't
            // make a real word (wed) a misspelling.
            count: { $0 == word ? count : corrector.shippedCount(of: $0, in: language) }) == nil
    }

    /// Uses a word needs in a language's dictionary to count as that
    /// language's on the spell checker's say-so outside its own sentences.
    private static let wellKnownCount = 100

    /// Candidates for the word currently being composed: fuzzy corrections of the
    /// (possibly misspelled) word first, then prefix completions to fill in.
    /// `isCancelled` is polled between the expensive stages so a request
    /// superseded by a newer keystroke stops burning CPU mid-pipeline.
    func completions(for word: String, language: KeyboardLanguage,
                     prevOne: String, prevTwo: String, isStartSentence: Bool, sentence: String? = nil,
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

        let personal = results.count
        // 2+3. Prefix completions interleaved with fuzzy corrections. The typed
        // word is often an exact prefix of the intended word (សួស្ដ → សួស្ដី),
        // and rare words lose the count-based correction ranking — so
        // completions must share the top bar slots rather than being appended
        // after up to 10 corrections (which starved them entirely).
        let languages = language == .khmer ? [] : latinLanguages(prevOne: prevOne, prevTwo: prevTwo)
        let corrections = corrector.correct(word: word, language: language, languages: languages,
                                            prevOne: prevOne, prevTwo: prevTwo,
                                            isStartSentence: isStartSentence, sentence: sentence,
                                            isCancelled: isCancelled)
        if isCancelled() { return [] }
        let langCodes = language == .khmer ? [AkkharaDictionary.langKhmer] : languages.map(\.dbLang)
        let prefixCompletions = typingSignposter.withIntervalSignpost("Prefix completions") {
            langCodes.map {
                dictionary?.completions(prefix: word, prevOne: prevOne, prevTwo: prevTwo, lang: $0, limit: 8) ?? []
            }.reduce([]) { interleave($0, $1) }
        }
        // Latin corrections already rank the words the typed text starts
        // (LatinRanker.weightPerExtraLetter), so the prefix completions only
        // fill in behind them, and stand in until the trees are built.
        // Khmer corrections don't, so there the two share the slots.
        // Roman→Khmer, when on, leads the Latin bar: its candidates come two
        // at a time ahead of the Latin ones, rather than behind a Latin
        // completion. A sentence already kept in Latin leaves the Latin
        // languages leading (AkkharaCorrector.correct).
        if SharedStore.romanCorrectionEnabled, !TypingEngine.containsKhmer(word),
           !TypingRules.isLatinContext(previous: [prevOne, prevTwo]) {
            let roman = corrections.filter { TypingEngine.containsKhmer($0) }
            let latin = corrections.filter { !TypingEngine.containsKhmer($0) }
            results.append(contentsOf: interleave(roman, latin, taking: 2) + prefixCompletions)
        } else if language == .khmer {
            results.append(contentsOf: interleave(prefixCompletions, corrections))
        } else {
            results.append(contentsOf: corrections + prefixCompletions)
        }

        // 4. Augment with the system spell checker's completions + guesses.
        let checkerIds = language == .khmer
            ? (Self.khmerCheckerSupported ? ["km"] : [])
            : languages.compactMap { Self.checkerLanguages[$0] }
        let checkerSignpost = typingSignposter.beginInterval("Spell checker", "\(word.count) letters")
        defer { typingSignposter.endInterval("Spell checker", checkerSignpost) }
        for langId in checkerIds where !isCancelled() {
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

        // A word the lead language already spells right needs no other
        // language's guesses (acceptable → accablé), and few of its own.
        if language != .khmer, let lead = languages.first, isValid(word, in: lead, isLead: true) {
            var latinKept = 0
            results = results.enumerated().filter { index, candidate in
                if index < personal || TypingEngine.containsKhmer(candidate)
                    || candidate.unicodeScalars.first?.properties.isEmojiPresentation == true { return true }
                guard corrector.count(of: candidate, in: lead) > 0, latinKept < Self.validWordLatinLimit else { return false }
                latinKept += 1
                return true
            }.map(\.element)
        }
        return dedupe(results, excluding: word, limit: 40)
    }

    /// Latin candidates kept beside a word that's already spelled right.
    private static let validWordLatinLimit = 6

    /// iOS-style auto-correction for the Latin word `word`, or nil to leave
    /// it as typed: the user's text replacements first (omw → On my way!),
    /// then, for a word no enabled language's spell checker accepts, the
    /// dictionary's best correction in context (prevOne, prevTwo — "you
    /// tbjnk" → think, which the checker has no guess for), in the sentence's
    /// language first, else a checker's top guess; for a real word of the
    /// sentence's language, a one-slip word the context strongly predicts
    /// instead. A word of any enabled language is never "corrected" into
    /// another (bonjour stays in an English sentence). Words that may be
    /// roman Khmer are left alone, since the Latin layout types those too,
    /// and so are words the user kept over an earlier correction (the kept
    /// list, which the container app lists and can remove from — not
    /// UITextChecker's learned words, which nothing here can take back).
    /// Without a
    /// language's system checker, a word counts as misspelled in it when the
    /// bundled dictionary doesn't know it.
    /// ponytail: trusts the top candidate; add a confidence margin
    /// (e.g. n-gram counts) if it corrects too eagerly.
    /// `taps`, where each letter of `word` was tapped, sharpen the misspelled
    /// word's picks (LatinRanker.tapChannel). `left`, the sentence before
    /// `word` as the neural model's tokens, lets it judge the English pick
    /// in place of the n-gram counts when the user chose it.
    func autocorrection(for word: String, prevOne: String, prevTwo: String,
                        taps: LatinRanker.Taps? = nil, left: [String]? = nil) -> String? {
        let range = NSRange(location: 0, length: (word as NSString).length)
        let languages = latinLanguages(prevOne: prevOne, prevTwo: prevTwo)
        let isMisspelled = { !languages.contains { self.isValid(word, in: $0, isLead: $0 == languages.first) } }
        // A lexicon entry that only recases the word (a contact named "To")
        // must not capitalise a real English word, nor override an
        // apostrophe twin (a contact "IM" vs Im → I'm); shortcuts (omw) still apply.
        func hasApostropheTwin(_ word: String, _ lead: LatinLanguage?, _ prevOne: String, _ prevTwo: String) -> Bool {
            guard let lead, let pick = corrector.latinCorrections(word: word, language: lead, prevOne: prevOne,
                                                                  prevTwo: prevTwo, isStartSentence: false).first
            else { return false }
            return pick.caseInsensitiveCompare(word) != .orderedSame && LatinRanker.plain(pick) == LatinRanker.plain(word)
        }
        if let replacement = lexicon?.entries.first(where: {
            $0.userInput.caseInsensitiveCompare(word) == .orderedSame
        })?.documentText, replacement != word,
           replacement.caseInsensitiveCompare(word) != .orderedSame
            || isMisspelled() && !hasApostropheTwin(word, languages.first, prevOne, prevTwo) {
            return replacement
        }
        if word == "i", languages.contains(.english) { return "I" }
        // What the user picked from the bar for this misspelling before.
        if let lead = languages.first, var learned = corrector.learnedCorrection(of: word), !corrector.isKept(word),
           corrector.appliesLearned(learned, to: word, prevOne: prevOne, prevTwo: prevTwo, language: lead) {
            // A sentence capital, bar a word with capitals of its own (Ios → iOS).
            if word.first?.isUppercase == true, learned == learned.lowercased() {
                learned = learned.prefix(1).uppercased() + learned.dropFirst()
            }
            return learned == word ? nil : learned
        }
        if languages.contains(.english), !corrector.isKept(word), let phrase = LatinRanker.phrase(for: word),
           !corrector.isRejected(phrase, of: word) {
            return phrase
        }
        // Letters only, and not an all-caps acronym.
        guard let lead = languages.first, word.count > 1, word.allSatisfy({ $0.isLetter || $0 == "'" }),
              word != word.uppercased(),
              !corrector.isKept(word),
              !corrector.mayBeRoman(word)
                || corrector.contextLanguage(prevOne: prevOne, prevTwo: prevTwo, enabled: languages, preferring: lastLanguage) != nil
                || corrector.mappingYieldsToLatin(word)
        else { return nil }
        // A word the dictionary knows leads its own corrections, so it's
        // left alone, bar its capitalisation (aaron → Aaron). A real word is
        // only replaced when the words before rule it out (do you wang).
        var guess: String?
        if isMisspelled() {
            // Each language's pick; the one fewest typos from the word wins
            // (an apostrophe or accent twin counts as none: doesnt is
            // doesn't, not French dont), the sentence's language on a tie.
            let picks = languages.compactMap { language in
                // The neural model's fit, mixed with how the user writes.
                let personal = corrector.latinPersonal[language], previous = prevTwo.lowercased()
                let fit = left.flatMap { left in
                    usesNeuralModel(for: language) ? { words in
                        let model = NeuralLM.bundled?.probabilities(of: words, after: left) ?? [:]
                        return personal?.adapted(model, prevTwo: previous) ?? model
                    } : nil
                }
                // Bar the corrections of it the user undid (AkkharaCorrector.reject).
                return corrector.latinCorrections(word: word, language: language, prevOne: prevOne, prevTwo: prevTwo,
                                                  isStartSentence: false, taps: taps, fit: fit)
                    .first { !corrector.isRejected($0, of: word) }
            }
            let typed = Array(word.lowercased().unicodeScalars)
            // A pick that's the word itself, when no dictionary knows it, is
            // a language too unsure to correct (French for nkt): it yields
            // to a sure one (English not), else leaves the word alone.
            let isKnown = languages.contains { corrector.count(of: word, in: $0) > 0 }
            func typos(_ pick: String) -> Int {
                if !isKnown, pick.caseInsensitiveCompare(word) == .orderedSame { return .max }
                return LatinRanker.plain(pick) == LatinRanker.plain(word) ? 0
                    : Levenshtein.typoDistance(typed, Array(pick.lowercased().unicodeScalars))
            }
            guess = picks.enumerated().min { (typos($0.element), $0.offset) < (typos($1.element), $1.offset) }?.element
                ?? languages.lazy.compactMap { language in
                Self.checkerLanguages[language].flatMap {
                    self.checker.guesses(forWordRange: range, in: word, language: $0)?.first
                }
            }.first
            // The dictionary holds the misspelling itself (ot): replace it
            // only as a real word the context rules out (i want ot → to).
            if guess?.caseInsensitiveCompare(word) == .orderedSame {
                guess = corrector.realWordCorrection(word: word, language: lead, prevOne: prevOne, prevTwo: prevTwo)
                    ?? guess
            }
            // Two words run together (thisis → this is): a split whose
            // bigram is common beats a pick that needed a typo fix, bar one
            // the typed text begins and the split is rarer than (awar is
            // aware, LatinRanker.splitBeats);
            // two common words with no bigram only one that needed two. Any
            // enabled language's words: a new sentence leads with the last
            // one seen, so English thisis may come with French leading.
            if word.allSatisfy(\.isLetter), let dictionary {
                let lower = word.lowercased(), pickTypos = guess.map(typos) ?? .max
                let pickCount = guess.map { pick in languages.map { corrector.count(of: pick, in: $0) }.max() ?? 0 } ?? 0
                let splits = LatinRanker.splits(of: lower)
                let halves = Set(splits.flatMap { $0.split(separator: " ").map(String.init) }).sorted()
                if pickTypos >= 1, let (split, count) = languages.lazy.compactMap({ language -> (String, Int)? in
                    let counts = dictionary.counts(for: splits, gram: 2, lang: language.dbLang)
                    return LatinRanker.bestSplit(of: lower, bigramCounts: counts).map { ($0, counts[$0] ?? 0) }
                }).first, LatinRanker.splitBeats(typed: lower, splitCount: count, pick: guess,
                                                                     pickCount: pickCount, pickTypos: pickTypos) {
                    guess = split
                } else if pickTypos >= 2, let split = languages.lazy.compactMap({
                    LatinRanker.bestUnigramSplit(of: lower, unigramCounts: dictionary.counts(for: halves, gram: 1, lang: $0.dbLang))
                }).first {
                    guess = split
                }
            }
            // Two typos away from a word the typed text only begins (implem
            // → simple, not implement) is an unfinished word more than a
            // misspelled one: left as typed. tools/latin_ngrams/prefix_bench.py
            if let pick = guess, typos(pick) >= 2,
               languages.contains(where: { dictionary?.completions(prefix: word.lowercased(), lang: $0.dbLang, limit: 1).isEmpty == false }) {
                guess = nil
            }
        } else if isValid(word, in: lead, isLead: true) {
            // The neural model judges an English real word once the next
            // word is typed (neuralLookbackCorrection), bar its apostrophe
            // twin (Ill be → I'll), which only an apostrophe tells apart.
            guess = corrector.realWordCorrection(word: word, language: lead, prevOne: prevOne, prevTwo: prevTwo,
                                                 twinsOnly: usesNeuralModel(for: lead))
        } else {
            // A word of another enabled language only (French dont, "of
            // which") gives way to the sentence language's apostrophe or
            // accent twin (don't), as it would with that language alone.
            // bonjour has no English twin, so it stays. In a sentence the
            // words before mark as the lead's, it also gives way to a typo
            // fix the previous word predicts: I disent → didn't (French
            // "they say"), while thank you merci stays, and so does a word
            // better known than the fix (continue a travailler, not trailer).
            // The lead's dictionary may hold the word itself (French problem,
            // 9 uses, beside problème, 1,993), which ranks first: look past it.
            // Neither when the word's own language knows it after the
            // previous one (on va, on a changé): "on" is English too.
            let previous = prevTwo.lowercased()
            let pick = corrector.latinCorrections(word: word, language: lead, prevOne: prevOne, prevTwo: prevTwo,
                                                  isStartSentence: false)
                .first { $0.caseInsensitiveCompare(word) != .orderedSame }
            if let pick, let dictionary,
               CorrectionRanker.isPairElsewhere(dictionary: dictionary, previous: previous, word: word, pick: pick,
                                                lang: lead.dbLang, others: languages.dropFirst().map(\.dbLang)) {
                guess = nil
            } else if let pick, LatinRanker.plain(pick) == LatinRanker.plain(word) {
                guess = pick
            } else if let pick, pick.caseInsensitiveCompare(word) != .orderedSame,
                      corrector.contextLanguage(prevOne: prevOne, prevTwo: prevTwo, enabled: languages, preferring: lastLanguage) == lead,
                      case let bigram = "\(previous) \(pick.lowercased())",
                      dictionary?.counts(for: [bigram], gram: 2, lang: lead.dbLang)[bigram] != nil,
                      corrector.count(of: pick, in: lead) >= languages.map({ corrector.count(of: word, in: $0) }).max() ?? 0 {
                guess = pick
            }
        }
        guard var guess, !corrector.isRejected(guess, of: word) else { return nil }
        // Accents from a language the word isn't a word of (cinema → cinéma,
        // cinema being English) only in a sentence the words before mark as
        // that language's: a new sentence leading with the last language
        // seen isn't enough.
        if LatinText.fold(guess) == LatinText.fold(word), guess.lowercased() != word.lowercased(),
           languages.contains(where: { corrector.count(of: guess, in: $0) == 0 && isValid(word, in: $0, isLead: true) }),
           !(corrector.contextLanguage(prevOne: prevOne, prevTwo: prevTwo, enabled: languages, preferring: lastLanguage)
               .map { corrector.count(of: guess, in: $0) > 0 } ?? false) {
            return nil
        }
        // Keep a capitalised first letter (sentence start, names).
        if word.first?.isUppercase == true, guess.first?.isLowercase == true {
            guess = guess.prefix(1).uppercased() + guess.dropFirst()
        }
        return guess == word ? nil : guess
    }

    /// A correction for `previous`, the misspelled word before the one being
    /// typed, that `word` settles: "Dont know" → Don't, as iOS offers by going
    /// back a word. Single-word auto-correction leaves `previous` alone when no
    /// pick is clearly ahead; here the pick must also form a bigram with `word`
    /// the dictionary knows well while `previous` forms none (prevOne, prevTwo
    /// are the words before `previous`). That bigram is the evidence of English,
    /// so a possible roman spelling (dont) or another language's word (French
    /// dont) doesn't veto it.
    func lookbackCorrection(previous: String, word: String, prevOne: String, prevTwo: String) -> String? {
        let languages = latinLanguages(prevOne: prevOne, prevTwo: prevTwo)
        guard let lead = languages.first, previous.count > 1, previous != previous.uppercased(),
              previous.allSatisfy({ $0.isLetter || $0 == "'" }), word.allSatisfy({ $0.isLetter || $0 == "'" }),
              !corrector.isKept(previous), !isValid(previous, in: lead, isLead: true),
              let dictionary else { return nil }
        let lower = previous.lowercased(), next = word.lowercased()
        let candidates = corrector.latinCorrections(word: previous, language: lead, prevOne: prevOne,
                                                    prevTwo: prevTwo, isStartSentence: false, tolerance: 1)
            .filter { $0.lowercased() != lower }
        let counts = dictionary.counts(for: ["\(lower) \(next)"] + candidates.map { "\($0.lowercased()) \(next)" },
                                       gram: 2, lang: lead.dbLang)
        guard counts["\(lower) \(next)"] == nil,
              var guess = candidates.first(where: { (counts["\($0.lowercased()) \(next)"] ?? 0) >= CorrectionRanker.realWordMinCount })
        else { return nil }
        if previous.first?.isUppercase == true, guess.first?.isLowercase == true {
            guess = guess.prefix(1).uppercased() + guess.dropFirst()
        }
        return guess
    }

    /// `previous` and `word` as one word, when the space between them was a
    /// slip (th is → this, beau tiful → beautiful), the inverse of a split,
    /// or took the place of a letter beside the space bar (pro lem →
    /// problem): only when one of the two is no word of any enabled
    /// language, so "some thing" and "a bout" stay two. `previous` is the word as typed, before any
    /// auto-correction (prevOne, prevTwo are the words before it). By the
    /// shipped counts: a run-together word the user typed once
    /// (akkharakeyboard) mustn't swallow the two typed apart.
    /// Without a system checker (Android), merely being in the dictionary
    /// doesn't make a part a word: it holds some junk (th 36, lem 8), so a
    /// part needs `wellKnownCount` uses there, and a pair the dictionary has
    /// seen (an ounce) stays two.
    func joinCorrection(previous: String, word: String, prevOne: String, prevTwo: String) -> String? {
        let languages = latinLanguages(prevOne: prevOne, prevTwo: prevTwo)
        let isWord = { (text: String) in languages.contains {
            Self.checkerLanguages[$0] == nil ? self.corrector.shippedCount(of: text, in: $0) >= Self.wellKnownCount
                : self.isValid(text, in: $0, isLead: $0 == languages.first)
        } }
        let isPair = { (dictionary: AkkharaDictionary, pair: String) in languages.contains {
            Self.checkerLanguages[$0] == nil
                && dictionary.counts(for: [pair], gram: 2, lang: $0.dbLang, includingLearned: false)[pair] != nil
        } }
        guard let dictionary, previous.allSatisfy(\.isLetter), word.allSatisfy(\.isLetter),
              previous.count == 1 || previous != previous.uppercased(),
              !corrector.isKept(previous), !corrector.isKept(word),
              !isWord(previous) || !isWord(word),
              case let (left, right) = (previous.lowercased(), word.lowercased()),
              !isPair(dictionary, "\(left) \(right)"),
              var joined = languages.lazy.compactMap({
                  LatinRanker.join(left, right, unigramCounts: dictionary.counts(
                      for: [left + right], gram: 1, lang: $0.dbLang, includingLearned: false))
              }).first ?? languages.lazy.compactMap({
                  LatinRanker.fill(left, right, unigramCounts: dictionary.counts(
                      for: LatinRanker.fills(left, right), gram: 1, lang: $0.dbLang, includingLearned: false))
              }).first
        else { return nil }
        if previous.first?.isUppercase == true { joined = joined.prefix(1).uppercased() + joined.dropFirst() }
        return joined
    }

    /// Whether real words of `language` are judged by the neural model: the
    /// user chose it, it's English, and the model loaded.
    private func usesNeuralModel(for language: LatinLanguage) -> Bool {
        language == .english && SharedStore.realWordModel == .neural && NeuralLM.bundled != nil
    }

    /// The neural model's correction of the real word `previous`, the word
    /// before the one being typed, now that `word` follows it: "I came form
    /// the" → from (NeuralLM). `left` is the sentence before `previous`, as
    /// the model's tokens; prevOne, prevTwo are its last two words. Only in
    /// an English sentence with the neural model chosen. Left alone, as by
    /// `autocorrection`: a capitalised word mid-sentence (a name), an
    /// acronym, a word the user kept, a possible roman spelling outside an
    /// English sentence, and a word of another enabled language
    /// (CorrectionRanker.belongsElsewhere).
    func neuralLookbackCorrection(previous: String, word: String, left: [String],
                                  prevOne: String, prevTwo: String) -> String? {
        let languages = latinLanguages(prevOne: prevOne, prevTwo: prevTwo)
        guard let lead = languages.first, usesNeuralModel(for: lead), let model = NeuralLM.bundled,
              let dictionary, let next = NeuralLM.tokens(in: word).first,
              previous.count > 1, previous.allSatisfy(\.isLetter),
              left.isEmpty ? previous != previous.uppercased() : previous == previous.lowercased(),
              case let lower = previous.lowercased(), model.knows(lower),
              !corrector.isKept(previous),
              !corrector.mayBeRoman(previous)
                || corrector.contextLanguage(prevOne: prevOne, prevTwo: prevTwo, enabled: languages, preferring: lastLanguage) != nil,
              case let leadCount = corrector.shippedCount(of: lower, in: lead),
              !languages.dropFirst().contains(where: {
                  CorrectionRanker.belongsElsewhere(count: corrector.count(of: lower, in: $0), leadCount: leadCount)
              }),
              isValid(previous, in: lead, isLead: true)
        else { return nil }
        let neighbours = NeuralLM.oneSlips(of: lower).filter(model.knows).sorted()
        let counts = dictionary.counts(for: neighbours, gram: 1, lang: lead.dbLang)
        guard var guess = model.replacement(for: lower, candidates: neighbours.filter { (counts[$0] ?? 0) > 0 },
                                            left: left, next: next)
        else { return nil }
        if previous.first?.isUppercase == true {
            guess = guess.prefix(1).uppercased() + guess.dropFirst()
        }
        return guess
    }

    /// Next-word predictions given the preceding context (used when no word is
    /// currently being typed, e.g. right after a space), in `langs` — by
    /// default Khmer and the enabled Latin languages. After Khmer, the Khmer
    /// model's picks for `sentence` (the text before, when known) lead: on
    /// held-out text its first is right 27.0% of the time, the n-gram
    /// tables' 23.5% (tools/khmer_ngrams/evaluate.py --lstm). Its likeliest
    /// words and the ones the user wrote after `prevTwo` compete, the model's
    /// odds mixed with the user's (PersonalNgrams.adapted).
    func nextWords(prevOne: String, prevTwo: String, langs: [Int32]? = nil, sentence: String? = nil) -> [String] {
        let langs = langs ?? [AkkharaDictionary.langKhmer] + SharedStore.latinLanguages.map(\.dbLang)
        let words = dictionary?.nextWords(prevOne: prevOne, prevTwo: prevTwo, langs: langs, limit: 6) ?? []
        let afterKhmer = prevTwo.first.map(CorrectionRanker.isKhmer) == true
            || (prevTwo == "<s>" && langs == [AkkharaDictionary.langKhmer])
        guard afterKhmer, let sentence, let model = NeuralLM.khmer,
              let left = corrector.khmerModelTokens(in: sentence),
              let picks = model.nextWords(after: left, limit: Self.neuralPool)
        else { return dedupe(words, excluding: nil, limit: 6) }
        let pool = dedupe(picks + corrector.personal.continuations(of: prevTwo).map(\.word),
                          excluding: nil, limit: .max)
        let fit = model.probabilities(of: pool, after: left) ?? [:]
        let mixed = corrector.personal.adapted(
            Dictionary(pool.map { ($0, fit[$0] ?? 0) }) { first, _ in first }, prevTwo: prevTwo)
        let lead = pool.sorted { mixed[$0] ?? 0 > mixed[$1] ?? 0 }.prefix(Self.neuralNextWords)
        return dedupe(lead + words, excluding: nil, limit: 6)
    }

    /// How many of the bar's next words the Khmer model (with the user's
    /// own use) picks, from how many of its likeliest.
    private static let neuralNextWords = 3
    private static let neuralPool = 20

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
