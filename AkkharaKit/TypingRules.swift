//
//  TypingRules.swift
//  AkkharaKit
//
//  The iOS keyboard's context rules for the English layout: when shift
//  engages by itself, and when a double space becomes ". ", plus how far a
//  space-bar drag moves the cursor. Pure functions of the text around the
//  cursor, so they are testable without a host.
//

#if canImport(UIKit)
import UIKit
#else
import Foundation
#endif

enum TypingRules {

    /// Count a bar pick of `khmer` for a spelling the custom dictionary maps
    /// to `custom`. `picks` holds, per spelling, the other word picked and how
    /// often in a row: picking a different word starts again, and picking the
    /// mapping's own word forgets it.
    static func countCustomPick(_ khmer: String, for roman: String, custom: String,
                                picks: inout [String: [String: Int]]) {
        picks[roman] = khmer == custom ? nil : [khmer: (picks[roman]?[khmer] ?? 0) + 1]
    }

    /// The word that now leads over the custom mapping: one picked twice in a row.
    static func customOverride(for roman: String, picks: [String: [String: Int]]) -> String? {
        picks[roman]?.first { $0.value >= 2 }?.key
    }

    /// Khmer selections include a roman prefix that French elision handling
    /// left outside the composing word (s’art → ស្អាត).
    static func replacementWord(before: String, word: String, suggestion: String) -> String {
        let containsKhmer = { (text: String) in
            text.unicodeScalars.contains { (0x1780...0x17FF).contains($0.value) }
        }
        let isLatinLetter = { (c: Character) in c.isLetter && !containsKhmer(String(c)) }
        guard containsKhmer(suggestion), !containsKhmer(word), before.hasSuffix(word),
              let first = word.first, isLatinLetter(first) else { return word }
        var result = word
        var head = before.dropLast(word.count)
        while head.last == "'" || head.last == "’" {
            let prefix = head.dropLast().reversed().prefix(while: isLatinLetter).reversed()
            guard !prefix.isEmpty else { break }
            result = String(prefix) + String(head.suffix(1)) + result
            head = head.dropLast(prefix.count + 1)
        }
        return result
    }

    /// Whether shift should be on for the next character, honouring the host
    /// field's capitalisation type like the system keyboard.
    static func autoCapitalizes(before: String, type: UITextAutocapitalizationType) -> Bool {
        switch type {
        case .none:
            return false
        case .allCharacters:
            return true
        case .words:
            return before.last?.isWhitespace ?? true
        default: // .sentences
            guard let last = before.last else { return true }
            if last.isNewline { return true }
            guard last.isWhitespace else { return false }
            guard let end = before.trimmingCharacters(in: .whitespacesAndNewlines).last else { return true }
            return ".!?".contains(end)
        }
    }

    /// Whether a space typed now turns the previous one into ". ": the text
    /// ends in exactly one space right after a word (Latin or Khmer; the
    /// caller picks "." or "។").
    static func isPeriodShortcut(before: String) -> Bool {
        guard before.last == " " else { return false }
        guard let previous = before.dropLast().last else { return false }
        // Khmer words often end in a dependent vowel or sign (ទៅ, ខ្ញុំ), which isn't a letter.
        return previous.isLetter || previous.isNumber || previous.unicodeScalars.last.map(isKhmer) == true
    }

    private static func isKhmer(_ s: Unicode.Scalar) -> Bool { (0x1780...0x17FF).contains(s.value) && !((0x17D4...0x17DA).contains(s.value) && s.value != 0x17D7) }

    /// The full stop to type: "។" after Khmer text (even on the Latin keyboard), else ".".
    static func periodMark(before: String, khmerKeyboard: Bool) -> String {
        khmerKeyboard || before.dropLast().last?.unicodeScalars.last.map(isKhmer) == true ? "។ " : ". "
    }

    /// iOS's Smart Punctuation for a key about to be typed: straight quotes
    /// become curly (opening at the start or after a space, bracket, dash or
    /// another opening quote, closing otherwise, so "don't" gets ’) and a
    /// second hyphen turns "--" into an em dash. Returns how many characters
    /// before the cursor to replace and the text to put there, or nil to type
    /// `key` as is.
    static func smartPunctuation(_ key: String, before: String, quotes: Bool, dashes: Bool)
        -> (replacing: Int, with: String)? {
        if dashes, key == "-", before.last == "-" { return (1, "—") }
        guard quotes, key == "\"" || key == "'" else { return nil }
        let opens = before.last.map { $0.isWhitespace || "([{<“‘\"'—–-".contains($0) } ?? true
        switch key {
        case "\"": return (0, opens ? "“" : "”")
        default: return (0, opens ? "‘" : "’")
        }
    }

    // MARK: - Khmer typing shortcuts

    /// Typing a dependent vowel twice adds the final consonant sign: no Khmer
    /// word repeats a vowel, so the second press is free to mean more.
    private static let doubledVowels: [Unicode.Scalar: String] = [
        "ា": "ាំ", "េ": "េះ", "ោ": "ោះ", "ែ": "ែះ", "ិ": "ិះ", "ុ": "ុះ",
    ]

    /// Khmer shortcuts for a key about to be typed: a doubled vowel (ា ា →
    /// ាំ), ញ + ំ → ខ្ញុំ (but not ្ញ, a subscript), and ។ twice → ៕.
    /// Returns how many scalars before the cursor to replace and the text to
    /// put there, or nil to type `key` as is.
    static func khmerShortcut(_ key: String, before: String) -> (replacing: Int, with: String)? {
        let scalars = before.unicodeScalars
        guard let last = scalars.last, let typed = key.unicodeScalars.first,
              key.unicodeScalars.count == 1 else { return nil }
        if typed == last, let expanded = doubledVowels[typed] { return (1, expanded) }
        if typed == "ំ", last == "ញ", scalars.dropLast().last != "្" { return (1, "ខ្ញុំ") }
        if typed == "។", last == "។" { return (1, "៕") }
        return nil
    }

    /// The mark the diacritic key should offer after `before`, per Khmer
    /// orthography: ៊ after អ ហ ស, ៏ after ក ដ, ៍ after ន, and the other of
    /// each pair when a mark was just typed (ក៏ ⇄ ក៍, ៉ → ៊). ៉ otherwise.
    static func diacriticMark(before: String) -> String {
        let scalars = Array(before.unicodeScalars.suffix(2))
        guard let last = scalars.last else { return "៉" }
        let beforeLast = scalars.count == 2 ? scalars[0] : nil
        switch last {
        case "អ", "ហ", "ស": return "៊"
        case "ក", "ដ": return "៏"
        case "ន": return "៍"
        case "៉": return "៊"
        case "៏" where beforeLast == "ក" || beforeLast == "ដ": return "៍"
        case "៍" where beforeLast == "ក" || beforeLast == "ដ": return "៏"
        default: return "៉"
        }
    }

    /// `key` with `mark` as its sub-label (typed by flick and the first hold
    /// item), when `key` is a diacritic key (NiDA's ់ has sub-label ៉, the
    /// Khmerism layout's key is ៉) and offers `mark`. The old sub-label moves
    /// into the hold popup.
    static func adaptingDiacritic(_ key: Key, to mark: String) -> Key {
        guard key.subLabel == "៉" || key.label == "៉", let sub = key.subLabel,
              mark != "៉", mark != sub, key.alternates.contains(mark) else { return key }
        var adapted = key
        adapted.subLabel = mark
        adapted.alternates = [sub] + key.alternates.filter { $0 != mark }
        return adapted
    }

    /// Move the cursor `steps` whole characters from index `from` in `text`
    /// (the context before and after the cursor, joined), clamped to `text`.
    /// Returns the new index and the UTF-16 offset for
    /// `adjustTextPosition(byCharacterOffset:)`, so a step never lands inside
    /// a Khmer cluster or an emoji.
    static func cursorMove(in text: [Character], from: Int, steps: Int) -> (index: Int, offset: Int) {
        let to = min(max(from + steps, 0), text.count)
        let units = text[min(from, to)..<max(from, to)].reduce(0) { $0 + $1.utf16.count }
        return (to, to >= from ? units : -units)
    }

    /// One visible character per drag step, keeping combining sequences and
    /// emoji intact. Tap/hold backspace may still remove individual Khmer marks.
    /// With `byWord`, a step takes the trailing spaces and the run of
    /// non-space characters before them.
    static func dragDeleteChunk(before: String, byWord: Bool = false) -> String {
        guard byWord else { return before.last.map(String.init) ?? "" }
        let trimmed = before.reversed().drop(while: \.isWhitespace)
        let word = trimmed.prefix(while: { !$0.isWhitespace })
        return String(before.suffix(before.count - trimmed.count + word.count))
    }

    /// Whether the words before the cursor (up to two, within the sentence)
    /// are written in Latin letters, so the user is keeping this sentence in
    /// Latin script: space then stops converting roman words to Khmer. Words
    /// without letters (numbers) and the n-gram tables' sentence-start token
    /// don't count either way; any Khmer script, or no words at all, means no.
    static func isLatinContext(previous words: [String]) -> Bool {
        let words = words.filter { $0 != sentenceStart && $0.contains(where: \.isLetter) }
        return !words.isEmpty && !words.contains { word in
            word.unicodeScalars.contains { (0x1780...0x17FF).contains($0.value) || (0x19E0...0x19FF).contains($0.value) }
        }
    }

    /// Whether the words before the cursor (up to two, within the sentence)
    /// read as English rather than roman Khmer, so the Latin layout should
    /// put English ahead of roman→Khmer. Every word must be an English word
    /// the dictionary knows; one that is also a roman spelling (mean → មាន,
    /// ban → បាន) only counts when it is very common in English (you, do).
    /// Khmer script or unknown words mean no. No context means no.
    static func isEnglishContext(previous words: [String], englishCount: (String) -> Int,
                                 isRomanSpelling: (String) -> Bool) -> Bool {
        contextLanguage(previous: words, enabled: [.english], count: { word, _ in englishCount(word) },
                        isRomanSpelling: isRomanSpelling) != nil
    }

    /// A rare Latin word can also be a Khmer spelling (ban → បាន). Keep it
    /// when the preceding words read as an enabled Latin language and that
    /// language has seen the phrase ending in this word (the ban). Context
    /// alone must not block a switch to an unambiguous roman spelling.
    static func preservesLatinWord(_ word: String, previous: [String], enabled: [LatinLanguage],
                                   count: (String, Int32, LatinLanguage) -> Int,
                                   isRomanSpelling: (String) -> Bool) -> Bool {
        guard !previous.contains(where: { $0.first.map(CorrectionRanker.isKhmer) ?? false }) else { return false }
        let word = latinWordKey(word)
        if enabled.contains(where: { count(word, 1, $0) >= commonEnglishCount }) { return true }
        guard let language = contextLanguage(previous: previous, enabled: enabled,
                                             count: { count($0, 1, $1) },
                                             isRomanSpelling: isRomanSpelling),
              count(word, 1, language) > 0, let last = previous.last else { return false }
        return count("\(latinWordKey(last)) \(word)", 2, language) > 0
    }

    static func latinWordKey(_ word: String) -> String {
        word.lowercased().replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: CharacterSet.letters.union(CharacterSet(charactersIn: "'")).inverted)
    }

    /// The enabled Latin language the words before the cursor (up to two,
    /// within the sentence) are written in, or nil when they don't read as
    /// any of them — the same test as `isEnglishContext`, per language. When
    /// several fit (on, a), `preferring` (the language the sentence was
    /// already in) wins if it is one of them, else the one whose counts know
    /// the words best, then the earlier in `enabled`. Counts are on one scale for every
    /// language (tools/latin_ngrams/build.py TARGET_TOTAL).
    static func contextLanguage(previous words: [String], enabled: [LatinLanguage],
                                count: (String, LatinLanguage) -> Int,
                                isRomanSpelling: (String) -> Bool,
                                preferring: LatinLanguage? = nil) -> LatinLanguage? {
        // "<s>" marks the sentence start, not a word ("<s> i" is just "i").
        let words = words.filter { $0 != sentenceStart }
            .map(latinWordKey)
            .filter { !$0.isEmpty }
        guard !words.isEmpty, words.allSatisfy({ LatinText.isLatinWord($0) }) else { return nil }
        var best: (language: LatinLanguage, total: Int)?
        for language in enabled {
            var total = 0
            let fits = words.allSatisfy { word in
                let n = count(word, language)
                total += n
                return n >= 100 && (n >= commonEnglishCount || !isRomanSpelling(word))
            }
            if fits, language == preferring { return language }
            if fits, total > best?.total ?? -1 { best = (language, total) }
        }
        return best?.language
    }

    /// Whether keeping `word` over its auto-correction keeps it for good: the
    /// second keep does. The first only notes it in `keptOnce`, so a slip
    /// kept by a stray tap (whay over what) is corrected again next time.
    static func keepsForGood(_ word: String, keptOnce: inout Set<String>) -> Bool {
        let key = word.lowercased()
        if keptOnce.remove(key) != nil { return true }
        keptOnce.insert(key)
        return false
    }

    /// Whether picking `word` from the bar for the real word `typed` (Its →
    /// It's) teaches the keyboard to correct `typed` that way: the second
    /// pick of the same word does. The first only notes it in `pickedOnce`
    /// (typed → word, lowercased), so one pick for a real word in one
    /// sentence doesn't correct it in every other. A misspelling learns on
    /// its first pick (AkkharaCorrector.learnCorrection).
    static func learnsRealWordPick(_ typed: String, as word: String, pickedOnce: inout [String: String]) -> Bool {
        let key = typed.lowercased(), pick = word.lowercased()
        if pickedOnce[key] == pick {
            pickedOnce[key] = nil
            return true
        }
        pickedOnce[key] = pick
        return false
    }

    /// `pick`, the word picked for `typed`, as it's learned: without the
    /// capital a sentence start gave both (Tesy → Test is test). An all-caps
    /// pick keeps its capitals (Usa → USA) unless `typed` was in caps too.
    static func learnedForm(of pick: String, for typed: String) -> String {
        guard typed.first?.isUppercase == true else { return pick }
        if pick.count > 1, pick == pick.uppercased() {
            return typed == typed.uppercased() ? pick.lowercased() : pick
        }
        return pick.prefix(1).lowercased() + pick.dropFirst()
    }

    /// Whether `word` is an all-caps word with its first letter lowercased
    /// (aN), as picks were once learned (`learnedForm`).
    static func isHalfCapital(_ word: String) -> Bool {
        let rest = word.dropFirst()
        return word.first?.isLowercase == true && rest.contains(where: \.isLetter)
            && !rest.contains(where: \.isLowercase)
    }

    /// Whether the correction `learned` from the user's picks may apply to
    /// `typed`, whatever the sentence. `count` and `learnedCount` are their
    /// counts in the shipped dictionary. A misspelling goes to any word; a
    /// real word (LatinRanker.realWordCount) is only
    /// - recased as the dictionary writes it (`recases`; id → ID, not us → US);
    /// - given its apostrophe or accent twin, bar one hardly anyone writes
    ///   (its → it's, not us → U's);
    /// - turned into another word when it isn't common (form → from, not
    ///   any → an), which would make it untypable.
    /// The last two also need the sentence (LatinRanker.sentencePrefers).
    static func appliesLearned(_ learned: String, to typed: String, count: Int, learnedCount: Int,
                               recases: Bool) -> Bool {
        if count < LatinRanker.realWordCount { return true }
        if learned.caseInsensitiveCompare(typed) == .orderedSame { return recases }
        if LatinRanker.plain(learned) == LatinRanker.plain(typed) {
            return !LatinRanker.isNoiseTwin(count: learnedCount, of: count)
        }
        return count < commonEnglishCount
    }

    /// Whether `typed` after `head` is the word whose correction there
    /// (`lastFix`) the user deleted to type it again. Not at the start of a
    /// field, where it may as well be a new message.
    static func isRetyped(_ typed: String, after head: String, lastFix: (head: String, typed: String)?) -> Bool {
        guard let lastFix, !head.isEmpty else { return false }
        return lastFix.head == head && lastFix.typed.lowercased() == typed.lowercased()
    }

    /// A Latin-language word used at least this often reads as that language
    /// even when it is also a roman spelling (you, do, ban).
    static let commonEnglishCount = 2000

    /// Sentence-start token in the n-gram tables.
    static let sentenceStart = "<s>"

    /// The roman words Space left in Latin at the end of `sentence` (the text
    /// before the cursor, cut to its sentence), the one being typed included:
    /// two to six of them, back to the Khmer or the sentence start before
    /// them, and nothing but letters and spaces. `span` is their text as typed.
    /// ponytail: six is as far as compare_pairs.py measured; a longer run gets nothing.
    static func romanRun(in sentence: String) -> (span: String, words: [String])? {
        let isGap = { (c: Character) in c.isWhitespace || c == "\u{200B}" }
        let tail = String(sentence.reversed().prefix { character in
            !character.unicodeScalars.contains { (0x1780...0x17FF).contains($0.value) }
        }.reversed())
        let span = String(tail.drop(while: isGap))
        let words = span.split(whereSeparator: isGap).map(String.init)
        guard (2...6).contains(words.count), let last = span.last, !isGap(last),
              words.allSatisfy({ word in
                  word.first != "'" && word.first != "’"
                      && word.allSatisfy { ($0.isASCII && $0.isLetter) || $0 == "'" || $0 == "’" }
              }) else { return nil }
        return (span, words)
    }

    /// Whether the neighbours `one` `two` read as a Latin language: it has
    /// seen them together, or both are very common in it. `count(key, gram)`.
    static func readsLatin(_ one: String, _ two: String, count: (String, Int32) -> Int) -> Bool {
        count("\(one) \(two)", 2) > 0 || min(count(one, 1), count(two, 1)) >= commonEnglishCount
    }

    /// The word typed twice running, as (the doubled text, the word with ៗ):
    /// `word` is the one being composed and `previous` the word before it,
    /// joined or spaced. Khmer writes a repeat as ក្រុមៗ.
    /// `typed` is the text before the cursor when it differs from `word`,
    /// as a roman spelling that converts to it.
    static func repeatedKhmerWord(before: String, word: String, previous: String,
                                  typed: String? = nil) -> (span: String, suggestion: String)? {
        guard !word.isEmpty, word == previous, !word.hasSuffix("ៗ"),
              word.unicodeScalars.allSatisfy({ (0x1780...0x17FF).contains($0.value) }) else { return nil }
        let typed = typed ?? word
        let head = before.dropLast(typed.count)
        let gap = head.reversed().prefix { $0.isWhitespace || $0 == "\u{200B}" }
        guard head.dropLast(gap.count).hasSuffix(previous) else { return nil }
        return (previous + String(gap.reversed()) + typed, word + "ៗ")
    }

    /// The letter a French layout's accent key (´, or ¨ ^ ` from its hold
    /// popup) and `letter` make together, such as é from ´ and e, or nil
    /// when the letter takes no such accent.
    static func deadKeyComposition(accent: Character, letter: String) -> String? {
        let marks: [Character: String] = ["´": "\u{301}", "`": "\u{300}", "^": "\u{302}", "¨": "\u{308}"]
        guard let mark = marks[accent], letter.count == 1, letter.first?.isLetter == true else { return nil }
        let composed = (letter + mark).precomposedStringWithCanonicalMapping
        return composed.unicodeScalars.count == 1 ? composed : nil
    }
}
