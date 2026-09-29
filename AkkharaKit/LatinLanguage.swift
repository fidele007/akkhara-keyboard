//
//  LatinLanguage.swift
//  AkkharaKit
//
//  The languages the Latin layout can suggest and correct in, and the text
//  rules they share. Several can be on at once, as with iOS multilingual
//  typing; the words before the cursor decide which one leads.
//

import Foundation

enum LatinLanguage: String, CaseIterable {
    case english = "en"
    case french = "fr"

    /// The `lang` column of the n-gram database.
    var dbLang: Int32 {
        switch self {
        case .english: return AkkharaDictionary.langEnglish
        case .french: return AkkharaDictionary.langFrench
        }
    }

    /// UITextChecker's language for spell checking.
    var checkerLocale: String {
        switch self {
        case .english: return "en_US"
        case .french: return "fr_FR"
        }
    }

    /// The language's own name, as iOS lists keyboards.
    var displayName: String {
        switch self {
        case .english: return "English"
        case .french: return "Français"
        }
    }

    /// Short label for the suggestion bar's toggle chips.
    var chipLabel: String { rawValue.uppercased() }

    /// `enabled` in the order the suggestion bar leads with: `leading` (the
    /// sentence's language) first when it's enabled, the rest in the user's order.
    static func ordered(_ enabled: [LatinLanguage], leading: LatinLanguage?) -> [LatinLanguage] {
        guard let leading, enabled.contains(leading) else { return enabled }
        return [leading] + enabled.filter { $0 != leading }
    }
}

enum LatinText {

    /// `word` without accents or case, for telling accent-only differences
    /// (etait / était, ca / ça) from real misspellings.
    static func fold(_ word: String) -> String {
        word.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
    }

    /// French elided words, kept apart from the word they lean on (l'homme →
    /// l' homme), as the n-gram data stores them. Keep in sync with
    /// tools/latin_ngrams/text_tokens.py ELISIONS.
    static let elisions: Set<String> = ["l", "d", "j", "m", "n", "s", "t", "c", "qu",
                                        "jusqu", "lorsqu", "puisqu", "quoiqu", "presqu"]

    /// Whether `word` (with its apostrophe, any case) is an elision: l', Qu'.
    static func isElision(_ word: String) -> Bool {
        let straight = word.replacingOccurrences(of: "’", with: "'")
        guard straight.hasSuffix("'") else { return false }
        return elisions.contains(String(straight.dropLast()).lowercased())
    }

    /// Space-separated words as n-gram context: curly apostrophes straightened
    /// (Smart Punctuation types ’) and elisions split off (l’homme → l' homme).
    static func contextWords(_ tokens: [String]) -> [String] {
        tokens.flatMap { token -> [String] in
            let straight = token.replacingOccurrences(of: "’", with: "'")
            guard let apostrophe = straight.firstIndex(of: "'"),
                  apostrophe != straight.index(before: straight.endIndex) else { return [straight] }
            let head = String(straight[...apostrophe])
            return isElision(head) ? [head, String(straight[straight.index(after: apostrophe)...])] : [straight]
        }
    }

    /// Whether `word` is written in Latin letters (a-z, accented, œ),
    /// apostrophes and hyphens only.
    static func isLatinWord(_ word: String) -> Bool {
        !word.isEmpty && word.unicodeScalars.contains { $0.properties.isAlphabetic }
            && word.unicodeScalars.allSatisfy { scalar in
                scalar == "'" || scalar == "’" || scalar == "-"
                    || ((0x41...0x24F).contains(scalar.value) && scalar.properties.isAlphabetic)
            }
    }
}
