//
//  TypingEngine.swift
//  AkkharaKeyboardExtension
//
//  What the keyboard offers for the text before the cursor: the bar's
//  candidates and the auto-correction space would apply, and the text
//  rules they rest on (the word being typed, its context, the sentence).
//  UI-free so the Android keyboard runs it too (android/core): the iOS
//  controller hands it the text and shows what it returns.
//

#if canImport(UIKit)
import UIKit
#else
import Foundation
#endif
#if canImport(os)
import os
#endif

final class TypingEngine {
    typealias Autocorrection = (word: String, correction: String, before: String)

    let suggestionProvider = SuggestionProvider()

    /// The bar's candidates for the text before the cursor, and the
    /// auto-correction space would apply: the iOS suggestion queue, or
    /// Android's engine thread.
    func computeSuggestions(before: String, language: KeyboardLanguage, midWord: Bool = false,
                                    autocorrects: (english: Bool, khmer: Bool, roman: Bool),
                                    taps: LatinRanker.Taps? = nil, applied: (text: String, word: String)? = nil,
                                    isCancelled: () -> Bool,
                                    publish: (Autocorrection?) -> Void = { _ in }) -> ([String], Bool, Autocorrection?) {
        AkkharaCorrector.shared.noteText(before)
        // A sum before the cursor is answered in the bar, and nothing is corrected.
        if !midWord, let result = Calculator.suggestion(before: before) { return ([result], true, nil) }
        let (word, prevOne, prevTwo) = composingContext(before: before)
        if isCancelled() { return ([], word.isEmpty, nil) }
        if word.isEmpty {
            // At the start of a sentence, the dictionary's common Khmer
            // sentence openers (Android offered nothing here). English is
            // left out: its openers would need capitalising.
            let atStart = prevTwo.isEmpty || prevTwo == "<s>"
            let sentence = Self.currentSentence(in: before)
            let suggestions = !atStart
                ? suggestionProvider.nextWords(prevOne: prevOne, prevTwo: prevTwo, sentence: sentence)
                : language == .khmer
                ? suggestionProvider.nextWords(prevOne: "<s>", prevTwo: "<s>", langs: [AkkharaDictionary.langKhmer],
                                               sentence: "")
                : []
            return (suggestions, true, nil)
        }
        let isStartSentence = Self.isSentenceStart(String(before.dropLast(word.count)))
        // The sentence before the word, for the Khmer model.
        let sentence = Self.currentSentence(in: String(before.dropLast(word.count)))
        // A Khmer word typed twice leads with the word and ៗ, which space or
        // punctuation applies like any auto-correction.
        let doubled = SharedStore.khmerRepeatEnabled && !midWord
            ? TypingRules.repeatedKhmerWord(before: before, word: word, previous: prevTwo) : nil
        func correction() -> (word: String, correction: String)? {
            if Self.containsKhmer(word) {
                return !autocorrects.khmer ? nil
                    : doubled.map { ($0.span, $0.suggestion) } ?? khmerAutocorrection(before: before)
            }
            // Converting a roman word to Khmer beats English auto-correction.
            if autocorrects.roman,
               let khmer = romanAutocorrection(word: word, prevOne: prevOne, prevTwo: prevTwo,
                                               isStartSentence: isStartSentence, sentence: sentence) {
                // A roman word that converts to the Khmer word before it.
                if SharedStore.khmerRepeatEnabled, !midWord,
                   let repeated = TypingRules.repeatedKhmerWord(before: before, word: khmer, previous: prevTwo,
                                                                typed: word) {
                    return (repeated.span, repeated.suggestion)
                }
                return (word, khmer)
            }
            guard autocorrects.english, !isCancelled() else { return nil }
            let head = String(before.dropLast(word.count))
            return phraseAutocorrection(before: before, word: word)
                ?? joinAutocorrection(before: before, word: word, applied: applied)
                ?? suggestionProvider.autocorrection(
                    for: word, prevOne: prevOne, prevTwo: prevTwo, taps: taps,
                    left: NeuralLM.tokens(in: Self.currentSentence(in: head))).map { (word, $0) }
                ?? lookbackAutocorrection(before: before, word: word)
        }
        // A space waits for the correction (settledAutocorrection), not the
        // bar's completions: find it first and publish it. A roman word's
        // Khmer comes from the roman ranking alone, which the completions
        // then reuse (AkkharaCorrector.rankRoman's cache).
        let stageStart = DispatchTime.now().uptimeNanoseconds
        func stage(_ name: String) {
            TimingLog.record(String(format: "%@ stage: %.1f ms (%d letters)", name,
                                    Double(DispatchTime.now().uptimeNanoseconds - stageStart) / 1e6, word.count))
        }
        let found = typingSignposter.withIntervalSignpost("Correction") { correction() }
        stage("correction")
        publish(found.map { ($0.word, $0.correction, before) })
        if isCancelled() { return ([], false, nil) }
        var suggestions = typingSignposter.withIntervalSignpost("Completions") {
            suggestionProvider.completions(for: word, language: language, prevOne: prevOne, prevTwo: prevTwo,
                                           isStartSentence: isStartSentence, sentence: sentence,
                                           isCancelled: isCancelled)
        }
        stage("completions (cumulative)")
        if let doubled {
            suggestions = [doubled.suggestion] + suggestions.filter { $0 != doubled.suggestion }
        } else if SharedStore.khmerRepeatEnabled, !midWord, !Self.containsKhmer(word),
                  TypingRules.repeatedKhmerWord(before: before, word: prevTwo, previous: prevTwo, typed: word) != nil,
                  suggestions.contains(prevTwo) {
            // A roman spelling of the Khmer word just before it: ៗ first, then
            // the plain word the user evidently means by it.
            suggestions = [prevTwo + "ៗ", prevTwo] + suggestions.filter { $0 != prevTwo }
        }
        if isCancelled() { return (suggestions, false, nil) }
        if !midWord, let run = romanRun(before: before) {
            suggestions = [run.khmer] + suggestions.filter { $0 != run.khmer }
        }
        stage("roman run (cumulative)")
        return (suggestions, false, found.map { ($0.word, $0.correction, before) })
    }

    // MARK: - Runs of roman words

    /// Roman words Space left in Latin (tov tais), read together as Khmer.
    struct RomanRun {
        /// Their text as typed, which a pick replaces.
        let span: String
        let romans: [String]
        let words: [String]
        /// The sentence before them.
        let sentence: String
        var khmer: String { words.joined() }
    }

    private let runLock = NSLock()
    /// The last text looked at and its run: a pick asks again for the one the bar shows.
    private var lastRun: (before: String, run: RomanRun?)?

    /// The run of roman words ending `before`, when it clearly spells Khmer
    /// (AkkharaCorrector.romanRun): a suggestion only, never what Space does.
    func romanRun(before: String) -> RomanRun? {
        // The kept words last: hasLearnedWord asks a system service, so only for a run found.
        guard SharedStore.romanCorrectionEnabled, let run = foundRun(before: before),
              !run.romans.contains(where: { AkkharaCorrector.shared.isKept($0) || UITextChecker.hasLearnedWord($0) })
        else { return nil }
        return run
    }

    private func foundRun(before: String) -> RomanRun? {
        let sentence = Self.currentSentence(in: before)
        guard let (span, romans) = TypingRules.romanRun(in: sentence) else { return nil }
        runLock.lock(); defer { runLock.unlock() }
        if let lastRun, lastRun.before == before { return lastRun.run }
        let head = Self.dropping(span, from: sentence)
        let run = AkkharaCorrector.shared.romanRun(romans, after: head)
            .map { RomanRun(span: span, romans: romans, words: $0, sentence: head) }
        // Cut short by the next keystroke, or the trees aren't built yet: nothing was found out.
        if SearchCancellation.isCancelled || AkkharaCorrector.shared.segmenter == nil { return nil }
        lastRun = (before, run)
        return run
    }

    /// Learn a picked `run` as if each of its words had been picked in turn;
    /// `learnsWords` when the field lets the keyboard learn what is typed.
    func learnPick(of run: RomanRun, learnsWords: Bool) {
        let ctx = composingContext(before: run.sentence)
        var (one, two) = ctx.word.isEmpty ? (ctx.prevOne, ctx.prevTwo) : (ctx.prevTwo, ctx.word)
        for (roman, word) in zip(run.romans, run.words) {
            AkkharaCorrector.shared.learn(roman: roman, khmer: word)
            if learnsWords { AkkharaCorrector.shared.learnWord(word, prevOne: one, prevTwo: two) }
            (one, two) = (two, word)
        }
    }

    /// A Khmer pick replaces the complete roman spelling, including a prefix
    /// that Latin suggestions treat as a French elision (s’art → ស្អាត).
    func replacementWord(before: String, suggestion: String, replacing: String? = nil) -> String {
        let word = replacing ?? composingContext(before: before).word
        return TypingRules.replacementWord(before: before, word: word, suggestion: suggestion)
    }

    /// The word before `word` and `word` as the phrase they misspell (day
    /// offs → days off), unless the user kept or undid it.
    private func phraseAutocorrection(before: String, word: String) -> (word: String, correction: String)? {
        guard SharedStore.latinLanguages.contains(.english),
              let previous = previousWord(before: before, word: word)?.0,
              case let typed = "\(previous) \(word)", let phrase = LatinRanker.phrase(for: typed),
              !AkkharaCorrector.shared.isKept(word), !AkkharaCorrector.shared.isRejected(phrase, of: typed)
        else { return nil }
        return (typed, phrase)
    }

    /// The auto-correction of the word before `word` that `word` settles,
    /// as the two words (typed span, correction) — "Dont know" → "Don't know",
    /// and with the neural model, "form the" → "from the".
    private func lookbackAutocorrection(before: String, word: String) -> (word: String, correction: String)? {
        guard case let (previous, earlier, one, two)? = previousWord(before: before, word: word),
              let fixed = suggestionProvider.lookbackCorrection(previous: previous, word: word,
                                                                prevOne: one, prevTwo: two)
                ?? suggestionProvider.neuralLookbackCorrection(
                    previous: previous, word: word, left: NeuralLM.tokens(in: Self.currentSentence(in: earlier)),
                    prevOne: one, prevTwo: two)
        else { return nil }
        return ("\(previous) \(word)", "\(fixed) \(word)")
    }

    /// The word before `word` and `word` as one, when the space between them
    /// was a slip (th is → this), as (typed span, correction). The word
    /// before is judged as typed, before `applied` auto-corrected it (th,
    /// made the, still joins is).
    private func joinAutocorrection(before: String, word: String,
                                    applied: (text: String, word: String)?) -> (word: String, correction: String)? {
        guard case let (previous, earlier, one, two)? = previousWord(before: before, word: word) else { return nil }
        let typed = applied.flatMap {
            $0.text == earlier + previous && !$0.word.contains(" ") ? $0.word : nil
        } ?? previous
        return suggestionProvider.joinCorrection(previous: typed, word: word, prevOne: one, prevTwo: two)
            .map { ("\(previous) \(word)", $0) }
    }

    /// The Latin word before `word` (one space between them), the text
    /// before it, and the two words before that as n-gram context.
    private func previousWord(before: String, word: String)
        -> (previous: String, earlier: String, one: String, two: String)? {
        let head = String(before.dropLast(word.count))
        guard head.hasSuffix(" "), case let rest = String(head.dropLast()),
              case let previous = Self.trailingWord(in: rest), !previous.isEmpty,
              case let earlier = String(rest.dropLast(previous.count)),
              earlier.last.map(\.isWhitespace) ?? true,
              !Self.containsKhmer(previous) else { return nil }
        var (one, two) = Self.previousTwoWords(in: Self.currentSentence(in: earlier))
        (one, two) = (one.lowercased(), two.lowercased())
        if two.isEmpty { (one, two) = ("<s>", "<s>") } else if one.isEmpty { one = "<s>" }
        return (previous, earlier, one, two)
    }

    /// The Khmer word the roman `word` auto-corrects to, when it is safe to
    /// commit silently (a custom mapping or a clearly dominant exact
    /// spelling, not a common English word — AkkharaCorrector.romanAutoCommit).
    /// Latin words before it mean the sentence is being kept in Latin, and a
    /// word the user kept stays roman.
    private func romanAutocorrection(word: String, prevOne: String, prevTwo: String,
                                     isStartSentence: Bool, sentence: String) -> String? {
        guard word.contains(where: \.isLetter),
              !TypingRules.isLatinContext(previous: [prevOne, prevTwo]),
              !AkkharaCorrector.shared.isKept(word), !UITextChecker.hasLearnedWord(word)
        else { return nil }
        return AkkharaCorrector.shared.romanAutoCommit(word: word, prevOne: prevOne, prevTwo: prevTwo,
                                                       isStartSentence: isStartSentence, sentence: sentence)
    }

    /// The auto-correction of the spaceless Khmer run before the cursor, as
    /// (typed span, correction). Runs mixing in other scripts, and spellings
    /// the user kept, are left alone.
    func khmerAutocorrection(before: String, settled: Bool = false) -> (word: String, correction: String)? {
        let run = Self.trailingWord(in: before)
        guard !run.isEmpty, run.unicodeScalars.allSatisfy({ (0x1780...0x17FF).contains($0.value) })
        else { return nil }
        let (one, two) = Self.previousTwoWords(in: Self.currentSentence(in: String(before.dropLast(run.count))))
        return AkkharaCorrector.shared.khmerAutocorrection(
            run: run, prevOne: one.isEmpty ? "<s>" : one, prevTwo: two.isEmpty ? "<s>" : two, settled: settled,
            isKept: { UITextChecker.hasLearnedWord($0) || AkkharaCorrector.shared.isKept(inside: $0) })
    }

    /// The word being composed plus its two preceding context words, for the
    /// given document context. Khmer is written without spaces, so a trailing
    /// Khmer run is split with the dictionary segmenter (when built): the
    /// run's last segment is the composing word and earlier segments provide
    /// the n-gram context. Leading numbers are kept outside the composing word.
    /// Doesn't touch the proxy, so it can run on `suggestionQueue`.
    func composingContext(before: String) -> (word: String, prevOne: String, prevTwo: String) {
        // A number before a word is already typed text: picking បាន for
        // 12barn must replace only barn. Keep digits inside roman spellings.
        let run = String(Self.trailingWord(in: before).drop(while: { $0.isNumber }))
        let contextBefore = String(before.dropLast(run.count))
        // N-gram context never crosses a sentence boundary.
        var (one, two) = Self.previousTwoWords(in: Self.currentSentence(in: contextBefore))
        var word = run
        let segmenter = AkkharaCorrector.shared.segmenter

        if run.isEmpty {
            // Right after a space/punctuation: the newest context token may
            // itself be a spaceless Khmer run — use its last two words.
            if let segmenter, Self.containsKhmer(two) {
                let words = segmenter.words(in: two)
                if let last = words.last {
                    one = words.count >= 2 ? words[words.count - 2] : one
                    two = last
                }
            }
        } else if let segmenter, Self.containsKhmer(run) {
            // A roman tail glued to Khmer text (e.g. សួស្ដីbay) is itself the
            // composing word: the Khmer segmenter maps Latin scalars to
            // "unknown" and splits the tail unpredictably, losing its first
            // letters. Only the Khmer part goes to the segmenter (as context).
            let tail = Self.trailingNonKhmer(in: run)
            let context: [String]
            if tail.isEmpty {
                let split = segmenter.composingSplit(of: run)
                word = split.composing
                context = split.context
            } else {
                word = tail
                context = segmenter.words(in: String(run.dropLast(tail.count)))
            }
            if context.count >= 2 {
                (one, two) = (context[context.count - 2], context[context.count - 1])
            } else if context.count == 1 {
                (one, two) = (two, context[0])
            }
        }

        // Missing leading context means start of sentence; the n-gram database
        // marks that with "<s>" (matches the Android setComposingTextBasedOnInput).
        // Its keys are lowercase, so "Do yui" must look up "do you", not "Do you".
        (one, two) = (one.lowercased(), two.lowercased())
        if two.isEmpty { return (word, "<s>", "<s>") }
        if one.isEmpty { return (word, "<s>", two) }
        return (word, one, two)
    }
    // MARK: - Learning

    /// Learn the Khmer run that a space, return or punctuation mark just
    /// ended, at the end of `before`: its dictionary words in context, less
    /// `picked`, the ones already learned as picks from the bar. Chunks no
    /// dictionary word covers (names, typos) are skipped. The run's letters
    /// when all of it was dictionary words, typed as meant, for the touch
    /// model; nil otherwise.
    func learnFinishedRun(before: String, picked: [String]) -> [Unicode.Scalar]? {
        guard let segmenter = AkkharaCorrector.shared.segmenter else { return nil }
        var text = before
        while let last = text.last, Self.isBoundary(last) { text.removeLast() }
        let run = Self.trailingWord(in: text)
        guard !run.isEmpty, run.unicodeScalars.allSatisfy({ (0x1780...0x17FF).contains($0.value) })
        else { return nil }
        var (one, two) = Self.previousTwoWords(in: Self.currentSentence(in: String(text.dropLast(run.count))))
        if two.isEmpty { (one, two) = ("<s>", "<s>") } else if one.isEmpty { one = "<s>" }
        var unlearnedPicks = picked
        let segments = segmenter.dictionarySegments(of: run)
        for segment in segments {
            if let index = unlearnedPicks.firstIndex(of: segment.text) {
                unlearnedPicks.remove(at: index)
            } else if !segment.isUnknown {
                AkkharaCorrector.shared.learnWord(segment.text, prevOne: one, prevTwo: two)
            }
            (one, two) = (two, segment.text)
        }
        return segments.contains(where: \.isUnknown) ? nil : run.unicodeScalars.filter(CharacterSet.letters.contains)
    }

    /// Learn the Latin word that a space, return or punctuation mark just
    /// ended, at the end of `before`, in its sentence's context. Not a word
    /// auto-correction just wrote (`applied`, the text it left): the
    /// keyboard would teach itself its own guesses, so a wrong one kept once
    /// (I'll be riht → rift) wins again the next time. The word's letters
    /// when it is a word of an enabled language, for the touch model.
    func learnFinishedLatinWord(before: String, applied: String?) -> [Unicode.Scalar]? {
        var text = before
        while let last = text.last, Self.isBoundary(last) { text.removeLast() }
        guard text != applied else { return nil }
        let word = Self.trailingWord(in: text)
        guard word.count > 1 || word.lowercased() == "a" || word.lowercased() == "i",
              word.allSatisfy({ $0.isLetter || $0 == "'" }), !Self.containsKhmer(word) else { return nil }
        learnLatin([word], after: text.dropLast(word.count))
        guard SharedStore.latinLanguages.contains(where: { AkkharaCorrector.shared.count(of: word, in: $0) > 0 })
        else { return nil }
        return Array(word.lowercased().unicodeScalars)
    }

    /// Learn the Latin `words`, in order, after the text `head` of their sentence.
    func learnLatin(_ words: [String], after head: Substring) {
        var (one, two) = TypingEngine.previousTwoWords(in: TypingEngine.currentSentence(in: String(head)))
        if two.isEmpty { (one, two) = ("<s>", "<s>") } else if one.isEmpty { one = "<s>" }
        for word in words {
            AkkharaCorrector.shared.learnLatinWord(word, prevOne: one, prevTwo: two)
            (one, two) = (two, word)
        }
    }
}

// MARK: - Text rules

extension TypingEngine {
    /// The characters after the cursor that finish the word it is inside
    /// (`before` ends in a word character and `after` starts with one). A
    /// Latin word runs to the next boundary. A spaceless Khmer run is cut by
    /// the segmenter: only a cursor inside one of its words counts, between
    /// two words it keeps ending the first. Mixed scripts are left alone.
    static func wordTail(before: String, after: String, segmenter: KhmerSegmenter? = nil) -> String {
        let head = trailingWord(in: before)
        let rest = String(after.prefix { !isBoundary($0) })
        guard !head.isEmpty, !rest.isEmpty else { return "" }
        let isKhmer: (String) -> Bool = { $0.unicodeScalars.allSatisfy { (0x1780...0x17FF).contains($0.value) } }
        guard containsKhmer(head + rest) else { return rest }
        guard let segmenter, isKhmer(head), isKhmer(rest) else { return "" }
        let run = head + rest
        let words = segmenter.words(in: run)
        guard run.hasSuffix(words.joined()) else { return "" }
        // Walk the words from the end of the run to the one holding the cursor.
        let cursorFromEnd = rest.unicodeScalars.count
        var wordEnd = 0
        for word in words.reversed() {
            let wordStart = wordEnd + word.unicodeScalars.count
            if cursorFromEnd > wordEnd && cursorFromEnd < wordStart {
                return String(String.UnicodeScalarView(rest.unicodeScalars.prefix(cursorFromEnd - wordEnd)))
            }
            wordEnd = wordStart
        }
        return ""
    }

    /// Sentence-ending characters (the Android WordTokenizer CHAR_END_SENTENCE
    /// set plus newline).
    private static let sentenceEnders: Set<Character> = [".", "?", "!", "។", "៕", "៘", "៚", "\n"]

    /// The text after the last sentence terminator.
    static func currentSentence(in text: String) -> String {
        if let boundary = text.lastIndex(where: { sentenceEnders.contains($0) }) {
            return String(text[text.index(after: boundary)...])
        }
        return text
    }

    /// `text` without its last `word`'s scalars (scalar-accurate for Khmer clusters).
    static func dropping(_ word: String, from text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.dropLast(word.unicodeScalars.count)))
    }

    /// Whether `text` contains any scalar from the Khmer block.
    static func containsKhmer(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x1780...0x17FF).contains($0.value) }
    }

    /// The trailing characters of `text` containing no Khmer scalar (a roman
    /// word typed directly after spaceless Khmer text).
    static func trailingNonKhmer(in text: String) -> String {
        var characters: [Character] = []
        for character in text.reversed() {
            if character.unicodeScalars.contains(where: { (0x1780...0x17FF).contains($0.value) }) { break }
            characters.append(character)
        }
        return String(characters.reversed())
    }

    /// Zero-width space: an invisible separator between Khmer words that
    /// other keyboards (Android Khmerlang among them) insert. Akkhara no
    /// longer types it but still reads it as a word boundary. Not Unicode
    /// whitespace, so it needs explicit handling.
    static let zeroWidthSpace: Character = "\u{200B}"

    /// The two whitespace-delimited words immediately preceding the cursor,
    /// returned as (older, newer) to match the Android context order. French
    /// elisions count as words of their own (l'homme → l' homme) and curly
    /// apostrophes are straightened, as the n-gram data stores them.
    static func previousTwoWords(in text: String) -> (String, String) {
        let tokens = LatinText.contextWords(
            text.split { $0.isWhitespace || $0.isNewline || $0 == zeroWidthSpace }.map(String.init))
        let newer = tokens.last ?? ""
        let older = tokens.count >= 2 ? tokens[tokens.count - 2] : ""
        return (older, newer)
    }

    /// Whether the cursor is at the start of a sentence (used to capitalise
    /// English corrections).
    static func isSentenceStart(_ contextBefore: String) -> Bool {
        let trimmed = contextBefore.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = trimmed.last else { return true }
        return ".!?".contains(last)
    }

    /// The run of word characters immediately preceding the cursor (the word
    /// currently being composed), mirroring the Android composing-word buffer.
    /// An apostrophe between Latin letters is part of the word (don't,
    /// k'nhom, s'aat), except after a French elision while French is on
    /// (l'homme ends at the l').
    static func trailingWord(in text: String) -> String {
        let isLatinLetter = { (c: Character) in c.isLetter && !containsKhmer(String(c)) }
        var start = text.endIndex
        while start > text.startIndex {
            let i = text.index(before: start)
            if !isBoundary(text[i]) { start = i; continue }
            guard text[i] == "'" || text[i] == "’", start < text.endIndex, isLatinLetter(text[start]),
                  i > text.startIndex, isLatinLetter(text[text.index(before: i)]) else { break }
            let head = String(text[..<i].reversed().prefix(while: isLatinLetter).reversed())
            if LatinText.isElision(head + "'"), SharedStore.latinLanguages.contains(.french) { break }
            start = i
        }
        return String(text[start...])
    }

    /// Whether `character` ends a word run: whitespace, punctuation, a
    /// symbol, or a zero-width space.
    static func isBoundary(_ character: Character) -> Bool {
        character.isWhitespace || character.isPunctuation || character.isSymbol
            || character == zeroWidthSpace
    }
}
