//
//  AkkharaDictionary.swift
//  AkkharaKit
//
//  Read-only access to the bundled n-gram database (akkhara.sqlite,
//  converted from Khmerlang's Android mobile-keyboard-data.bin). Provides the two
//  query paths used by the suggestion bar:
//    - prefix completion of the word being typed (unigrams, per language)
//    - next-word prediction from context (bi-/tri-grams)
//  This mirrors SpellCorrector.getNextWords / the word-completion path, using
//  frequency counts for ranking. No network is required.
//

import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

final class AkkharaDictionary {

    /// Language codes as stored in the database (matches the Android app).
    static let langKhmer: Int32 = 0
    static let langEnglish: Int32 = 1
    /// Added by Akkhara (tools/latin_ngrams/build.py --lang fr).
    static let langFrench: Int32 = 2

    private let path: String
    private let dbLock = NSLock()
    private var db: OpaquePointer?

    /// The user's learned Khmer counts, blended into every Khmer query. Set
    /// once, before the first query.
    var personal: PersonalNgrams?
    /// The user's learned counts per Latin language (by `lang`), blended
    /// into that language's queries like `personal` into Khmer's. Set
    /// once, before the first query.
    var latinPersonal: [Int32: PersonalNgrams] = [:]

    /// The learned counts for `lang`, if the user has any.
    func personal(for lang: Int32) -> PersonalNgrams? {
        lang == Self.langKhmer ? personal : latinPersonal[lang]
    }

    /// Opens the bundled database, or the one at `path` (tests pass the
    /// source tree's copy).
    init?(path: String? = EngineResources.url(forResource: "akkhara", withExtension: "sqlite")?.path) {
        guard let path else { return nil }
        self.path = path
        // FULLMUTEX: the same connection is used from the main thread (completions)
        // and the background tree-build thread (corrector).
        if sqlite3_open_v2(Self.immutableURI(path), &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_URI, nil) != SQLITE_OK {
            sqlite3_close(db)
            return nil
        }
    }

    /// `immutable=1` makes SQLite take no file locks. The keyboard can be
    /// suspended mid-query, and iOS kills a process that sleeps holding a
    /// database lock (0xdead10cc). The file is read-only and never changes
    /// under an open connection, so locking buys nothing.
    private static func immutableURI(_ path: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "?#%")
        return "file:" + (path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path) + "?immutable=1"
    }

    deinit {
        sqlite3_close(db)
    }

    // MARK: - Queries

    /// Ambiguous aliases accepted literally, without deriving prefix or typo
    /// guesses from them. Older databases without this table have none.
    func literalRomanSpellings() -> [String: Set<String>] {
        var result: [String: Set<String>] = [:]
        query("SELECT roman, word FROM roman_literal_alias", bind: { _ in }) { stmt in
            if let roman = column(stmt, 0), let word = column(stmt, 1) {
                result[roman, default: []].insert(word)
            }
        }
        return result
    }

    func suggestionOnlyRomanSpellings() -> [String: Set<String>] {
        var result: [String: Set<String>] = [:]
        query("SELECT roman, word FROM roman_literal_alias WHERE suggest_only=1", bind: { _ in }) { stmt in
            if let roman = column(stmt, 0), let word = column(stmt, 1) {
                result[roman, default: []].insert(word)
            }
        }
        return result
    }

    /// Words that begin with `prefix` for the given language: those seen after
    /// the context words `prevOne prevTwo` first (tri-gram, then bi-gram),
    /// then the rest by frequency, each blended with the user's own use.
    /// Without context this is plain frequency order.
    func completions(prefix: String, prevOne: String = "", prevTwo: String = "",
                     lang: Int32, limit: Int32) -> [String] {
        guard !prefix.isEmpty else { return [] }
        return ranked(prefix: prefix, prevOne: prevOne, prevTwo: prevTwo, langs: [lang],
                      limit: Int(limit), unigrams: true)
    }

    /// Likely next words given the previous one/two words (tri-gram then bi-gram),
    /// ranked by frequency and de-duplicated. `langs` restricts them to those
    /// languages (nil: any), which matters for the "<s>" sentence-start
    /// context every language shares, and for leaving out a Latin language
    /// the user turned off.
    func nextWords(prevOne: String, prevTwo: String, langs: [Int32]? = nil, limit: Int) -> [String] {
        ranked(prefix: "", prevOne: prevOne, prevTwo: prevTwo, langs: langs, limit: limit, unigrams: false)
    }

    /// How often each character follows `prefix` across the words of
    /// `langs`, summed over word counts: after "th", e far outweighs w. Empty
    /// when no word continues `prefix`; an empty prefix gives the characters
    /// words start with.
    func nextCharacterCounts(prefix: String, langs: [Int32]) -> [Unicode.Scalar: Int] {
        guard !langs.isEmpty else { return [:] }
        let upper = Self.upperBound(of: prefix) ?? "\u{10FFFF}"
        var counts: [Unicode.Scalar: Int] = [:]
        // The language list is Int32s, so it's safe to inline.
        let sql = """
            SELECT substr(keyword, ?, 1), SUM(count) FROM ngram
            WHERE gram = 1 AND keyword > ? AND keyword < ? AND lang IN (\(langs.map(String.init).joined(separator: ",")))
            GROUP BY 1
            """
        query(sql) { stmt in
            sqlite3_bind_int(stmt, 1, Int32(prefix.unicodeScalars.count + 1))
            sqlite3_bind_text(stmt, 2, prefix, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 3, upper, -1, SQLITE_TRANSIENT)
        } row: { stmt in
            guard let next = column(stmt, 0)?.unicodeScalars.first else { return }
            counts[next, default: 0] += Int(sqlite3_column_int64(stmt, 1))
        }
        return counts
    }

    /// `nextCharacterCounts` for Khmer, written without spaces: as often as
    /// `prefix` is a whole word, the next character may start another word
    /// instead, so the characters words start with get that share.
    func nextCharacterCounts(unspaced prefix: String, lang: Int32) -> [Unicode.Scalar: Int] {
        if wordStarts[lang] == nil {
            wordStarts[lang] = nextCharacterCounts(prefix: "", langs: [lang])
        }
        let starts = wordStarts[lang] ?? [:]
        // A word not begun: every Khmer word's first letter, already counted.
        guard !prefix.isEmpty else { return starts }
        var counts = nextCharacterCounts(prefix: prefix, langs: [lang])
        let ends = Double(self.counts(for: [prefix], gram: 1, lang: lang)[prefix] ?? 0)
        guard ends > 0 else { return counts }
        let total = Double(starts.values.reduce(0, +))
        for (scalar, count) in starts {
            counts[scalar, default: 0] += Int(ends * Double(count) / total)
        }
        return counts
    }

    /// The characters `lang`'s words start with, by summed count; filled on
    /// first use by `nextCharacterCounts(unspaced:lang:)` (one thread only: the
    /// keyboard's letter-count queue).
    private var wordStarts: [Int32: [Unicode.Scalar: Int]] = [:]

    /// Candidates starting with `prefix` (any word when empty), in tiers:
    /// after `prevOne prevTwo`, after `prevTwo`, then (with `unigrams`)
    /// alone. Each tier is ranked by count blended with the user's use;
    /// later tiers only fill what earlier ones leave.
    private func ranked(prefix: String, prevOne: String, prevTwo: String, langs: [Int32]?,
                        limit: Int, unigrams: Bool) -> [String] {
        let langList = langs.map { $0.map(String.init).joined(separator: ",") }
        var results: [String] = []
        var seen = Set<String>()

        func collect(gram: Int32, context: String) {
            let contextPrefix = context.isEmpty ? "" : context + " "
            let keyPrefix = contextPrefix + prefix
            guard results.count < limit, let upper = Self.upperBound(of: keyPrefix) else { return }
            var rows: [(word: String, count: Int)] = []
            // The language list is Int32s, so it's safe to inline.
            let sql = """
                SELECT keyword, count FROM ngram
                WHERE gram = ? AND keyword >= ? AND keyword < ?\(langList.map { " AND lang IN (\($0))" } ?? "")
                ORDER BY count DESC LIMIT ?
                """
            query(sql) { stmt in
                sqlite3_bind_int(stmt, 1, gram)
                sqlite3_bind_text(stmt, 2, keyPrefix, -1, SQLITE_TRANSIENT)
                sqlite3_bind_text(stmt, 3, upper, -1, SQLITE_TRANSIENT)
                sqlite3_bind_int(stmt, 4, Int32(limit * 3))
            } row: { stmt in
                guard let keyword = column(stmt, 0) else { return }
                rows.append((String(keyword.dropFirst(contextPrefix.count)), Int(sqlite3_column_int(stmt, 1))))
            }
            // The user's learned counts, from the stores of the languages asked for.
            var learned: [(word: String, count: Int)] = []
            for lang in langs ?? [Self.langKhmer] + latinPersonal.keys.sorted() {
                guard let store = personal(for: lang) else { continue }
                learned += context.isEmpty ? store.completions(prefix: prefix)
                    : store.continuations(of: context).filter { $0.word.hasPrefix(prefix) }
            }
            for word in Self.blend(rows, learned: learned, limit: limit * 3)
            where results.count < limit && !word.isEmpty && word != "<s>" && word != prefix
                && !word.contains(" ") && seen.insert(word.lowercased()).inserted {
                results.append(word)
            }
        }

        if !prevTwo.isEmpty {
            if !prevOne.isEmpty { collect(gram: 3, context: "\(prevOne) \(prevTwo)") }
            collect(gram: 2, context: prevTwo)
        }
        if unigrams { collect(gram: 1, context: "") }
        return results
    }

    /// Dictionary candidates re-ranked with the user's counts. Each learned
    /// use is worth half the strongest dictionary candidate in the list, so a
    /// word used twice draws level with it and a third use takes the lead,
    /// whatever the context's scale.
    static func blend(_ dictionary: [(word: String, count: Int)],
                      learned: [(word: String, count: Int)], limit: Int) -> [String] {
        guard !learned.isEmpty else { return dictionary.prefix(limit).map(\.word) }
        let unit = max(dictionary.map(\.count).max() ?? 0, 2) / 2
        var scores: [String: Int] = [:]
        for (word, count) in dictionary { scores[word] = count }
        for (word, count) in learned { scores[word, default: 0] += count * unit }
        return scores.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(limit).map(\.key)
    }

    /// Khmer words whose romanisation (a comma-separated list in `other`) begins
    /// with `prefix`, ranked by frequency. A cheap roman→Khmer fallback used
    /// while the fuzzy-correction BK-trees are still building.
    func romanCompletions(prefix: String, limit: Int32) -> [String] {
        guard !prefix.isEmpty else { return [] }
        let literalOnly = literalRomanSpellings()
        let excludedWords = Set(literalOnly.filter {
            $0.key != prefix && $0.key.hasPrefix(prefix)
        }.values.flatMap { $0 })
        let sql = """
            SELECT keyword, other FROM ngram
            WHERE gram = 1 AND lang = 0 AND (other LIKE ? OR other LIKE ?)
            ORDER BY count DESC LIMIT ?
            """
        var results: [String] = []
        query(sql) { stmt in
            sqlite3_bind_text(stmt, 1, "\(prefix)%", -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 2, "%,\(prefix)%", -1, SQLITE_TRANSIENT)
            // Filtering aliases may discard rows; fetch enough to fill the list.
            sqlite3_bind_int64(stmt, 3, Int64(limit) + Int64(excludedWords.count))
        } row: { stmt in
            if let word = column(stmt, 0) {
                let variants = (column(stmt, 1) ?? "").split(separator: ",").map(String.init)
                if results.count < Int(limit), variants.contains(where: {
                    $0 == prefix || ($0.hasPrefix(prefix) && literalOnly[$0]?.contains(word) != true)
                }) {
                    results.append(word)
                }
            }
        }
        return results
    }

    /// Whether `roman` is exactly one of the stored romanisations of a Khmer
    /// word. The check behind mayBeRoman while the roman trees are building.
    func hasRomanSpelling(_ roman: String) -> Bool {
        guard !roman.isEmpty else { return false }
        let sql = """
            SELECT 1 FROM ngram
            WHERE gram = 1 AND lang = 0
              AND (other = ?1 OR other LIKE ?1 || ',%' OR other LIKE '%,' || ?1 OR other LIKE '%,' || ?1 || ',%')
            LIMIT 1
            """
        var found = false
        query(sql) { stmt in
            sqlite3_bind_text(stmt, 1, roman, -1, SQLITE_TRANSIENT)
        } row: { _ in
            found = true
        }
        return found
    }

    /// Iterate all unigrams for a language (word, other, count), most frequent
    /// first. Used to build the fuzzy-correction BK-trees and the segmenter.
    func forEachUnigram(lang: Int32, _ body: (String, String, Int) -> Void) {
        let sql = """
            SELECT keyword, other, count FROM ngram
            WHERE gram = 1 AND lang = ? AND keyword != '<s>'
            ORDER BY count DESC
            """
        query(sql) { stmt in
            sqlite3_bind_int(stmt, 1, lang)
        } row: { stmt in
            if let word = column(stmt, 0) {
                body(word, column(stmt, 1) ?? "", Int(sqlite3_column_int(stmt, 2)))
            }
        }
    }

    /// Frequency counts for a set of exact keywords (unigram/bigram/trigram),
    /// filtered by language. Used to context-rank correction candidates.
    /// `includingLearned` false leaves out the user's own counts.
    func counts(for keys: [String], lang: Int32, includingLearned: Bool = true) -> [String: Int] {
        guard !keys.isEmpty else { return [:] }
        let placeholders = Array(repeating: "?", count: keys.count).joined(separator: ",")
        let sql = "SELECT keyword, count FROM ngram WHERE lang = ? AND keyword IN (\(placeholders))"
        var out: [String: Int] = [:]
        query(sql) { stmt in
            sqlite3_bind_int(stmt, 1, lang)
            for (index, key) in keys.enumerated() {
                sqlite3_bind_text(stmt, Int32(index + 2), key, -1, SQLITE_TRANSIENT)
            }
        } row: { stmt in
            if let keyword = column(stmt, 0) {
                out[keyword] = Int(sqlite3_column_int(stmt, 1))
            }
        }
        if includingLearned { addLearned(to: &out, keys: keys, gram: nil, lang: lang) }
        return out
    }

    /// Like `counts(for:lang:)`, restricted to one n-gram order. Sentinel
    /// keys repeat across orders ("<s> <s>" is both a bigram and a trigram
    /// prefix row), so a mixed lookup can return either count.
    func counts(for keys: [String], gram: Int32, lang: Int32, includingLearned: Bool = true) -> [String: Int] {
        guard !keys.isEmpty else { return [:] }
        let placeholders = Array(repeating: "?", count: keys.count).joined(separator: ",")
        let sql = "SELECT keyword, count FROM ngram WHERE gram = ? AND lang = ? AND keyword IN (\(placeholders))"
        var out: [String: Int] = [:]
        query(sql) { stmt in
            sqlite3_bind_int(stmt, 1, gram)
            sqlite3_bind_int(stmt, 2, lang)
            for (index, key) in keys.enumerated() {
                sqlite3_bind_text(stmt, Int32(index + 3), key, -1, SQLITE_TRANSIENT)
            }
        } row: { stmt in
            if let keyword = column(stmt, 0) {
                out[keyword] = Int(sqlite3_column_int(stmt, 1))
            }
        }
        if includingLearned { addLearned(to: &out, keys: keys, gram: Int(gram), lang: lang) }
        return out
    }

    /// Those of `words` the shipped dictionary has in any language,
    /// whatever the user's own counts say.
    func shipped(_ words: [String]) -> Set<String> {
        guard !words.isEmpty else { return [] }
        var out: Set<String> = []
        // In batches, under SQLite's limit on bound values.
        for start in stride(from: 0, to: words.count, by: 900) {
            let batch = words[start..<min(start + 900, words.count)]
            let placeholders = Array(repeating: "?", count: batch.count).joined(separator: ",")
            query("SELECT keyword FROM ngram WHERE gram = 1 AND keyword IN (\(placeholders))") { stmt in
                for (index, word) in batch.enumerated() {
                    sqlite3_bind_text(stmt, Int32(index + 1), word, -1, SQLITE_TRANSIENT)
                }
            } row: { stmt in
                if let keyword = column(stmt, 0) { out.insert(keyword) }
            }
        }
        return out
    }

    /// What one learned use adds to a raw count, per n-gram order: about ten
    /// average entries of that order. Khmer averages 261 / 150 / 81, the
    /// Latin languages about 178 / 95 / 38.
    /// ponytail: fixed weights; derive them from context totals if learned
    /// words rank too high or too low in corrections.
    static let learnedWeight = [1: 2500, 2: 1500, 3: 1000]
    static let latinLearnedWeight = [1: 1800, 2: 900, 3: 350]

    /// Adds the user's counts for `keys` (of order `gram`, or any) to `out`.
    private func addLearned(to out: inout [String: Int], keys: [String], gram: Int?, lang: Int32) {
        guard let store = personal(for: lang) else { return }
        let weights = lang == Self.langKhmer ? Self.learnedWeight : Self.latinLearnedWeight
        for (key, count) in store.counts(for: keys) {
            let order = key.split(separator: " ").count
            guard gram == nil || gram == order, let weight = weights[order] else { continue }
            out[key, default: 0] += count * weight
        }
    }

    // MARK: - Helpers

    /// Runs `sql`, handing each row to `row`. A connection that fails
    /// before its first row is reopened and the query run once more: when
    /// the database file is replaced under the keyboard (an app update, a
    /// reinstall), SQLite invalidates the open file, and every query after
    /// would come back empty — no counts, so no corrections but the system
    /// checker's.
    private func query(_ sql: String,
                       bind: (OpaquePointer?) -> Void,
                       row: (OpaquePointer?) -> Void) {
        for attempt in 0..<2 {
            dbLock.lock()
            let db = self.db
            dbLock.unlock()
            var stmt: OpaquePointer?
            var rows = 0, rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
            if rc == SQLITE_OK {
                bind(stmt)
                rc = sqlite3_step(stmt)
                while rc == SQLITE_ROW {
                    row(stmt)
                    rows += 1
                    rc = sqlite3_step(stmt)
                }
            }
            sqlite3_finalize(stmt)
            // A broken file, not a bad query: that would reopen on every call.
            guard [SQLITE_IOERR, SQLITE_CORRUPT, SQLITE_CANTOPEN, SQLITE_NOTADB].contains(rc & 0xff),
                  rows == 0, attempt == 0 else { return }
            reopen(replacing: db)
        }
    }

    /// Opens the database afresh in place of the connection `broken`,
    /// unless another thread already has.
    /// ponytail: the broken connection is left open, never closed, so a
    /// query still running on it on another thread can't touch a freed
    /// handle; one leaked connection per replaced file.
    private func reopen(replacing broken: OpaquePointer?) {
        dbLock.lock(); defer { dbLock.unlock() }
        guard db == broken else { return }
        var fresh: OpaquePointer?
        if sqlite3_open_v2(Self.immutableURI(path), &fresh, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_URI, nil) == SQLITE_OK {
            db = fresh
        } else {
            sqlite3_close(fresh)
        }
    }

    /// Exclusive upper bound for a binary-collated prefix range scan: the input
    /// with its last Unicode scalar incremented by one.
    static func upperBound(of prefix: String) -> String? {
        var scalars = Array(prefix.unicodeScalars)
        while let last = scalars.last {
            if last.value < 0x10FFFF, let next = Unicode.Scalar(last.value + 1) {
                scalars[scalars.count - 1] = next
                return String(String.UnicodeScalarView(scalars))
            }
            scalars.removeLast()
        }
        return nil
    }
}

private func column(_ stmt: OpaquePointer?, _ index: Int32) -> String? {
    guard let cString = sqlite3_column_text(stmt, index) else { return nil }
    return String(cString: cString)
}
