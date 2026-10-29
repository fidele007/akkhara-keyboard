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
        let previous = before.dropLast().last
        return previous?.isLetter == true || previous?.isNumber == true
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

    /// What one step of a backspace drag deletes from the end of `before`:
    /// the word before the cursor with the spaces and punctuation after it
    /// (`don't. ` in one go), or a line break on its own. Khmer runs have no
    /// spaces between words, so a Khmer run gives up only its last word, as
    /// `lastKhmerWord` splits it.
    static func dragDeleteChunk(before: String, lastKhmerWord: (String) -> String?) -> String {
        let isBreak = { (c: Character) in c.isWhitespace || c.isPunctuation || c.isSymbol || c == "\u{200B}" }
        var text = Substring(before)
        if text.last?.isNewline == true { return String(text.removeLast()) }
        var tail = ""
        while let c = text.last, isBreak(c), !c.isNewline {
            tail.insert(text.removeLast(), at: tail.startIndex)
        }
        // An apostrophe inside a word (don't, k'nhom) is part of it.
        let run = String(text.reversed().prefix { !isBreak($0) || $0 == "'" || $0 == "’" }.reversed())
        let isKhmer = run.unicodeScalars.contains { (0x1780...0x17FF).contains($0.value) }
        let word = isKhmer ? lastKhmerWord(run).flatMap { run.hasSuffix($0) && !$0.isEmpty ? $0 : nil } ?? run : run
        return word + tail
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
            .map { $0.lowercased().replacingOccurrences(of: "’", with: "'")
                .trimmingCharacters(in: CharacterSet.letters.union(CharacterSet(charactersIn: "'")).inverted) }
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

    /// A Latin-language word used at least this often reads as that language
    /// even when it is also a roman spelling (you, do, ban).
    static let commonEnglishCount = 2000

    /// Sentence-start token in the n-gram tables.
    static let sentenceStart = "<s>"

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
