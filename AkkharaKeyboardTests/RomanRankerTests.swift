import XCTest
import SQLite3

final class RomanRankerTests: XCTestCase {

    // MARK: - Synthetic dictionary

    private func makeRanker(_ entries: [(String, String)], counts: [String: Int]) -> RomanRanker {
        RomanRanker(entries: entries.map { (roman: $0.0, word: $0.1) }, counts: counts)
    }

    private let noCounts: ([String], Int32) -> [String: Int] = { _, _ in [:] }

    func testSharedSpellingRanksTheCommonerWordFirst() {
        let ranker = makeRanker([("tov", "ទៅ"), ("tov", "ទៅឯ")], counts: ["ទៅ": 58083, "ទៅឯ": 3])
        let ranked = ranker.rank("tov", fuzzy: [("tov", 0)], prevOne: "<s>", prevTwo: "<s>",
                                 counts: noCounts)
        XCTAssertEqual(ranked.map(\.word), ["ទៅ", "ទៅឯ"])
        XCTAssertTrue(RomanRanker.isSafeAutoCommit(ranked))
    }

    /// A word the user picked for a spelling the dictionary lacks ranks as an
    /// exact match: over a commoner word one typo away, and safe to commit.
    func testLearnedSpellingRanksAsExact() {
        let ranker = makeRanker([("kor", "ក៏")], counts: ["ក៏": 27239, "មក": 27879])
        let ranked = ranker.rank("mor", fuzzy: [("kor", 1)], learned: ["មក"], prevOne: "<s>", prevTwo: "<s>",
                                 counts: noCounts, limit: nil)
        XCTAssertEqual(ranked.map(\.word), ["មក", "ក៏"])
        XCTAssertEqual(ranked.first?.match, .exact)
        XCTAssertTrue(RomanRanker.isSafeAutoCommit(ranked))
    }

    /// A run is read as a whole: the word after settles the one before.
    func testARunIsReadTogetherAndOnlyWhenOneReadingLeads() {
        let options = [["អ្នក": 1.0, "នាក់": 1.0], ["ទៅ": 1.0]]
        let after = ["អ្នក": 0.9, "នាក់": 0.1]
        XCTAssertEqual(RomanRanker.readRun(options) { words, run in
            Dictionary(uniqueKeysWithValues: words.map { ($0, run.last.flatMap { after[$0] } ?? 0.5) })
        }, ["អ្នក", "ទៅ"])
        XCTAssertNil(RomanRanker.readRun(options) { words, _ in Dictionary(uniqueKeysWithValues: words.map { ($0, 0.5) }) })
        XCTAssertNil(RomanRanker.readRun(options) { _, _ in nil })
    }

    /// Regression: "nov" → នៅ is one edit from "tov" and commoner than ទៅ;
    /// that typo guess must not stop space from committing ទៅ.
    func testCommonerFuzzyNeighbourDoesNotBlockAutoCommit() {
        let ranker = makeRanker([("tov", "ទៅ"), ("nov", "នៅ")], counts: ["ទៅ": 58083, "នៅ": 89312])
        let ranked = ranker.rank("tov", fuzzy: [("tov", 0), ("nov", 1)], prevOne: "<s>", prevTwo: "<s>",
                                 counts: noCounts, limit: nil)
        XCTAssertEqual(ranked.map(\.word), ["ទៅ", "នៅ"])
        XCTAssertTrue(RomanRanker.isSafeAutoCommit(ranked))
    }

    /// Regression: "kdam" → ក្ដាម (count 18) lost to frequent near-misses and
    /// was cut by the limit; an exact match is never trimmed.
    func testLimitNeverDropsAnExactMatch() {
        var entries = [("kdam", "ក្ដាម")], counts = ["ក្ដាម": 18]
        var fuzzy: [(roman: String, distance: Int)] = [("kdam", 0)]
        for i in 0..<10 {
            entries.append(("kam\(i)", "ពាក្យ\(i)")); counts["ពាក្យ\(i)"] = 5000
            fuzzy.append(("kam\(i)", 1))
        }
        let ranked = makeRanker(entries, counts: counts)
            .rank("kdam", fuzzy: fuzzy, prevOne: "<s>", prevTwo: "<s>", counts: noCounts, limit: 3)
        XCTAssertTrue(ranked.contains { $0.word == "ក្ដាម" })
    }

    func testEvenlySplitSpellingIsNotAutoCommitted() {
        let ranker = makeRanker([("neak", "អ្នក"), ("neak", "នាក់")], counts: ["អ្នក": 500, "នាក់": 400])
        let ranked = ranker.rank("neak", fuzzy: [("neak", 0)], prevOne: "<s>", prevTwo: "<s>",
                                 counts: noCounts)
        XCTAssertEqual(ranked.first?.word, "អ្នក")
        XCTAssertFalse(RomanRanker.isSafeAutoCommit(ranked))
    }

    func testContextOutranksRawFrequency() {
        let ranker = makeRanker([("neak", "អ្នក"), ("neak", "នាក់")], counts: ["អ្នក": 500, "នាក់": 400])
        // "ពីរ នាក់" (two people) is a strong bigram; "ពីរ អ្នក" never occurs.
        let counts: ([String], Int32) -> [String: Int] = { keys, gram in
            let table: [Int32: [String: Int]] = [1: ["ពីរ": 100], 2: ["ពីរ នាក់": 60]]
            return table[gram, default: [:]].filter { keys.contains($0.key) }
        }
        let ranked = ranker.rank("neak", fuzzy: [("neak", 0)], prevOne: "<s>", prevTwo: "ពីរ",
                                 counts: counts)
        XCTAssertEqual(ranked.first?.word, "នាក់")
    }

    func testFuzzyAndPrefixMatchesNeverAutoCommit() {
        let ranker = makeRanker([("srolanh", "ស្រឡាញ់")], counts: ["ស្រឡាញ់": 1000])
        let typo = ranker.rank("srolamh", fuzzy: [("srolanh", 1)], prevOne: "<s>", prevTwo: "<s>",
                               counts: noCounts)
        XCTAssertEqual(typo.map(\.word), ["ស្រឡាញ់"])
        XCTAssertFalse(RomanRanker.isSafeAutoCommit(typo))

        let prefix = ranker.rank("srol", fuzzy: [], prevOne: "<s>", prevTwo: "<s>", counts: noCounts)
        XCTAssertEqual(prefix.map(\.word), ["ស្រឡាញ់"])
        XCTAssertFalse(RomanRanker.isSafeAutoCommit(prefix))
    }

    func testExactMatchBeatsACommonerPrefixCompletion() {
        let ranker = makeRanker([("ka", "ក៏"), ("kar", "ការ")], counts: ["ក៏": 41383, "ការ": 62277])
        let ranked = ranker.rank("ka", fuzzy: [("ka", 0)], prevOne: "<s>", prevTwo: "<s>",
                                 counts: noCounts)
        XCTAssertEqual(ranked.map(\.word), ["ក៏", "ការ"])
    }

    func testLiteralAliasMatchesExactlyButDoesNotCreatePrefixGuesses() {
        let ranker = RomanRanker(entries: [("teas", "ផ្ទះ"), ("te", "ទេ")],
                                 literalOnly: ["teas": ["ផ្ទះ"]],
                                 counts: ["ផ្ទះ": 10000, "ទេ": 100])
        let full = ranker.rank("teas", fuzzy: [("teas", 0)],
                               prevOne: "<s>", prevTwo: "<s>", counts: noCounts)
        XCTAssertEqual(full.first?.word, "ផ្ទះ")
        XCTAssertEqual(full.first?.match, .exact)
        let prefix = ranker.rank("te", fuzzy: [("te", 0)],
                                 prevOne: "<s>", prevTwo: "<s>", counts: noCounts)
        XCTAssertEqual(prefix.map(\.word), ["ទេ"])
    }

    func testLiteralAliasDoesNotCreateFuzzyGuessesWithNeuralFit() {
        let ranker = RomanRanker(entries: [("yu", "យូរ"), ("yub", "យប់"), ("yy", "និយាយ"), ("yy", "យាយ")],
                                 generated: [("yy", "និយាយ", 0.9)],
                                 literalOnly: ["yy": ["និយាយ"]],
                                counts: ["យូរ": 100, "យប់": 10, "និយាយ": 10000, "យាយ": 100])
        for fit: (([String]) -> [String: Double])? in [nil, { _ in
            ["យូរ": 0.01, "យប់": 0.01, "និយាយ": 0.98]
        }] {
            let ranked = ranker.rank("yu", fuzzy: [("yu", 0), ("yy", 1)],
                                     prevOne: "<s>", prevTwo: "<s>", counts: noCounts, fit: fit)
            XCTAssertEqual(Set(ranked.map(\.word)), ["យូរ", "យប់", "យាយ"])
        }
    }

    func testLongerInputStillLetsContextSelectACorrection() {
        let ranker = makeRanker([("rak", "រ៉ាក"), ("neak", "អ្នក")],
                                counts: ["រ៉ាក": 1, "អ្នក": 10000])
        let ranked = ranker.rank("rak", fuzzy: [("rak", 0), ("neak", 2)],
                                 prevOne: "<s>", prevTwo: "<s>", counts: noCounts)
        XCTAssertEqual(ranked.first?.word, "អ្នក")
        XCTAssertFalse(RomanRanker.isSafeAutoCommit(ranked))
    }

    func testImportedAliasIsSelectableButNeverAutoCommitted() {
        let ranker = RomanRanker(entries: [("new", "ពាក្យ"), ("new", "ផ្សេង")],
                                 literalOnly: ["new": ["ពាក្យ"]],
                                 suggestionOnly: ["new": ["ពាក្យ"]],
                                 counts: ["ពាក្យ": 10000, "ផ្សេង": 1])
        let ranked = ranker.rank("new", fuzzy: [("new", 0)],
                                 prevOne: "<s>", prevTwo: "<s>", counts: noCounts)
        XCTAssertEqual(ranked.first?.word, "ពាក្យ")
        XCTAssertEqual(ranked.first?.match, .alias)
        XCTAssertFalse(RomanRanker.isSafeAutoCommit(ranked))
    }

    /// te → ទេ commits though the suggestion-only te → តែ (expanded_spellings.tsv)
    /// is 14.9 times less likely: a selection-only spelling holds an
    /// established one back less than another established one does.
    func testAliasHoldsBackAnAutoCommitLessThanAnExactRival() {
        func commits(_ rival: RomanRanker.Match, _ ratio: Double) -> Bool {
            RomanRanker.isSafeAutoCommit([
                RomanRanker.Candidate(word: "ទេ", score: ratio, match: .exact),
                RomanRanker.Candidate(word: "តែ", score: 1, match: rival)])
        }
        XCTAssertTrue(commits(.alias, 14.9))
        XCTAssertFalse(commits(.exact, 14.9))
        XCTAssertFalse(commits(.alias, 2))
        // An alias ranked above an exact rival must not hide it.
        XCTAssertFalse(RomanRanker.isSafeAutoCommit([
            RomanRanker.Candidate(word: "ទេ", score: 15, match: .exact),
            RomanRanker.Candidate(word: "តែ", score: 1, match: .alias),
            RomanRanker.Candidate(word: "តើ", score: 0.9, match: .exact)]))
    }

    func testGeneratedSpellingReachesItsWordButNeverAutoCommits() {
        let ranker = RomanRanker(entries: [(roman: "chea", word: "ជា")],
                                 generated: [(roman: "jea", word: "ជា", probability: 0.05)],
                                 counts: ["ជា": 131865])
        let ranked = ranker.rank("jea", fuzzy: [("jea", 0)], prevOne: "<s>", prevTwo: "<s>",
                                 counts: noCounts, limit: nil)
        XCTAssertEqual(ranked.map(\.word), ["ជា"])
        XCTAssertEqual(ranked.first?.match, .fuzzy)
        XCTAssertFalse(RomanRanker.isSafeAutoCommit(ranked))
    }

    /// A generated spelling counts as roman Khmer, so English auto-correction
    /// leaves "jea" alone for ជា.
    func testGeneratedSpellingIsASpelling() {
        let ranker = RomanRanker(entries: [(roman: "chea", word: "ជា")],
                                 generated: [(roman: "jea", word: "ជា", probability: 0.05)],
                                 counts: ["ជា": 131865])
        XCTAssertTrue(ranker.isSpelling("chea"))
        XCTAssertTrue(ranker.isSpelling("jea"))
        XCTAssertFalse(ranker.isSpelling("think"))
        XCTAssertTrue(ranker.words(spelledBy: "jea").isEmpty)
    }

    // MARK: - Shipped dictionary

    /// Common words whose romanisation another (rare) word shares. The
    /// retired Roman2Khmer model got every one of these wrong at a sentence start
    /// (e.g. "tov" → ត្រូវ, តួយ៉ាង), which is what prompted RomanRanker.
    func testCommonSharedSpellingsOverTheShippedDictionary() throws {
        let path = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AkkharaKeyboardExtension/akkhara.sqlite")
        var db: OpaquePointer?
        try XCTSkipUnless(sqlite3_open_v2(path.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
                          "akkhara.sqlite not readable at \(path.path)")
        defer { sqlite3_close(db) }

        func rows(_ sql: String, bind: (OpaquePointer?) -> Void = { _ in },
                  _ body: (OpaquePointer?) -> Void) {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            bind(stmt)
            while sqlite3_step(stmt) == SQLITE_ROW { body(stmt) }
        }
        func text(_ stmt: OpaquePointer?, _ column: Int32) -> String {
            sqlite3_column_text(stmt, column).map { String(cString: $0) } ?? ""
        }

        var entries: [(roman: String, word: String)] = []
        var unigrams: [String: Int] = [:]
        rows("SELECT keyword, other, count FROM ngram WHERE gram = 1 AND lang = 0 AND keyword != '<s>'") { stmt in
            let word = text(stmt, 0)
            unigrams[word] = Int(sqlite3_column_int(stmt, 2))
            for variant in text(stmt, 1).split(separator: ",") {
                let roman = variant.trimmingCharacters(in: .whitespaces).lowercased()
                if !roman.isEmpty { entries.append((roman, word)) }
            }
        }
        let dictionary = try XCTUnwrap(AkkharaDictionary(path: path.path))
        let ranker = RomanRanker(entries: entries, literalOnly: dictionary.literalRomanSpellings(),
                                 suggestionOnly: dictionary.suggestionOnlyRomanSpellings(),
                                 counts: unigrams)
        let counts: ([String], Int32) -> [String: Int] = { keys, gram in
            var out: [String: Int] = [:]
            for key in keys {
                rows("SELECT count FROM ngram WHERE gram = ? AND lang = 0 AND keyword = ?", bind: { stmt in
                    sqlite3_bind_int(stmt, 1, gram)
                    sqlite3_bind_text(stmt, 2, key, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                }) { stmt in out[key] = Int(sqlite3_column_int(stmt, 0)) }
            }
            return out
        }

        // pi and ka lead but don't auto-commit at a sentence start: ពីរ and
        // កា open sentences too often (ក៏ only 3:1 over កា).
        for (roman, expected, commits) in [("tov", "ទៅ", true), ("nov", "នៅ", true), ("ban", "បាន", true),
                                           ("mean", "មាន", true), ("pi", "ពី", false), ("kar", "ការ", true),
                                           ("min", "មិន", true), ("ka", "ការ", false),
                                           ("knhom", "ខ្ញុំ", true), ("nh", "ខ្ញុំ", true),
                                           ("koat", "គាត់", true), ("yg", "យើង", false),
                                           ("teas", "ផ្ទះ", true), ("tais", "ផ្ទះ", true),
                                           ("yy", "និយាយ", false)] {
            let ranked = ranker.rank(roman, fuzzy: [(roman, 0)], prevOne: "<s>", prevTwo: "<s>",
                                     counts: counts, limit: nil)
            XCTAssertEqual(ranked.first?.word, expected, "\(roman) ranked \(ranked.map(\.word))")
            XCTAssertEqual(RomanRanker.isSafeAutoCommit(ranked), commits, "\(roman) auto-commit")
        }

        // Brand names stay Latin even after Khmer, but their Khmer still leads the bar
        // (merge_brands_km.py). Other names keep converting.
        for (roman, commits) in [("disney", false), ("facebook", false), ("google", false), ("toyota", false),
                                 ("japan", true), ("america", true)] {
            let ranked = ranker.rank(roman, fuzzy: [(roman, 0)], prevOne: "ទៅ", prevTwo: "ខ្ញុំ",
                                     counts: counts, limit: nil)
            XCTAssertTrue(ranked.first.map { ranker.words(spelledBy: roman).contains($0.word) } ?? false, roman)
            XCTAssertEqual(RomanRanker.isSafeAutoCommit(ranked), commits, "\(roman) auto-commit")
        }

        // A chat spelling extending "te" must not push the existing ទេ pick
        // out of the two Khmer slots ("teas" → ផ្ទះ did so in the first batch).
        let te = ranker.rank("te", fuzzy: [("te", 0)], prevOne: "ចង់", prevTwo: "នៅ",
                             counts: counts, limit: nil)
        XCTAssertTrue(te.prefix(2).contains { $0.word == "ទេ" })
        let yu = ranker.rank("yu", fuzzy: [("yu", 0), ("yy", 1)],
                             prevOne: "ម៉ោង", prevTwo: "<num>", counts: counts, limit: nil)
        XCTAssertEqual(yu.prefix(2).map(\.word), ["យូរ", "យប់"])
        XCTAssertTrue(dictionary.romanCompletions(prefix: "teas", limit: 100).contains("ផ្ទះ"))
        XCTAssertFalse(dictionary.romanCompletions(prefix: "te", limit: 100).contains("ផ្ទះ"))
        XCTAssertEqual(dictionary.romanCompletions(prefix: "te", limit: 2).count, 2)
        let ban = ranker.rank("ban", fuzzy: [("ban", 0)], prevOne: "ខ្ញុំ", prevTwo: "ចង់",
                              counts: counts, limit: nil)
        XCTAssertEqual(ban.first?.word, "បាន")
        XCTAssertTrue(RomanRanker.isSafeAutoCommit(ban))

        // "na" spells ណា and នរណា: the words before it decide which leads.
        for (one, two, expected) in [("<s>", "គ្មាន", "នរណា"), ("<s>", "តើ", "នរណា"),
                                     ("<s>", "ពេល", "ណា"), ("<s>", "យ៉ាង", "ណា")] {
            let ranked = ranker.rank("na", fuzzy: [("na", 0)], prevOne: one, prevTwo: two,
                                     counts: counts, limit: nil)
            XCTAssertEqual(ranked.first?.word, expected, "na after \(two)")
        }

        // User-supplied spellings stay selectable even when frequent fuzzy
        // neighbours outrank them (es → អេះ has a low corpus count).
        let tree = BKTree()
        for roman in Set(entries.map(\.roman)).sorted() { tree.add(roman, other: "") }
        for (roman, expected) in [("jeur", "ជឿ"), ("es", "អេះ"), ("marn", "ប៉ុន្មាន"),
                                  ("tor", "ត"), ("roak", "រ៉ោក"), ("rak", "រ៉ាក"),
                                  ("kyei", "ខ្ញី"), ("boak", "បោក"), ("lin", "លីន"),
                                  ("pkhom", "បង្ខំ")] {
            let fuzzy = tree.search(Array(roman.unicodeScalars), tolerance: roman.count <= 2 ? 1 : 2)
                .map { (roman: $0.word, distance: $0.distance) }
            let ranked = ranker.rank(roman, fuzzy: fuzzy, prevOne: "<s>", prevTwo: "<s>",
                                     counts: counts, limit: 2)
            XCTAssertTrue(ranked.contains { $0.word == expected && $0.match == .exact }, roman)
        }
    }

    /// With the neural model's fit, the sentence decides an evenly split
    /// spelling the n-gram counts can't, and widens the prefix completions
    /// scored so a rarer word the sentence calls for still makes the bar.
    func testNeuralFitDecidesBetweenSpellings() {
        let entries = [("neak", "អ្នក"), ("neak", "នាក់")]
            + (0..<RomanRanker.prefixCandidates).map { ("nea\($0)x", "word\($0)") } + [("neaz", "rare")]
        var counts = ["អ្នក": 40000, "នាក់": 39000, "rare": 1]
        for i in 0..<RomanRanker.prefixCandidates { counts["word\(i)"] = 100 }
        let ranker = makeRanker(entries, counts: counts)
        let plain = ranker.rank("neak", fuzzy: [("neak", 0)], prevOne: "មនុស្ស", prevTwo: "ពីរ",
                                counts: noCounts, limit: nil)
        XCTAssertEqual(plain.first?.word, "អ្នក")
        let fitted = ranker.rank("neak", fuzzy: [("neak", 0)], prevOne: "មនុស្ស", prevTwo: "ពីរ",
                                 counts: noCounts, fit: { _ in ["នាក់": 0.84, "អ្នក": 0.001] }, limit: nil)
        XCTAssertEqual(fitted.first?.word, "នាក់")
        XCTAssertTrue(RomanRanker.isSafeAutoCommit(fitted))
        // "nea": "rare" is past the n-gram ranking's completions, not the model's.
        XCTAssertFalse(ranker.rank("nea", fuzzy: [], prevOne: "<s>", prevTwo: "<s>", counts: noCounts, limit: nil)
            .contains { $0.word == "rare" })
        XCTAssertEqual(ranker.rank("nea", fuzzy: [], prevOne: "<s>", prevTwo: "<s>", counts: noCounts,
                                   fit: { _ in ["rare": 0.9] }).first?.word, "rare")
    }

    /// A short prefix's completions are kept once gathered: asked again, or
    /// with the model's wider cut first, they rank as if gathered afresh.
    func testKeptCompletionsRankAsFresh() {
        let entries = (0..<500).map { ("n\($0)", "w\($0)") }
        let counts = Dictionary(uniqueKeysWithValues: (0..<500).map { ("w\($0)", $0 % 97) })
        func words(_ ranker: RomanRanker, fit: Bool) -> [String] {
            ranker.rank("n", fuzzy: [], prevOne: "<s>", prevTwo: "<s>", counts: noCounts,
                        fit: fit ? { _ in [:] } : nil, limit: nil).map(\.word)
        }
        let plain = words(makeRanker(entries, counts: counts), fit: false)
        let fitted = words(makeRanker(entries, counts: counts), fit: true)
        XCTAssertEqual(plain.count, RomanRanker.prefixCandidates)
        XCTAssertEqual(fitted.count, RomanRanker.neuralPrefixCandidates)
        let ranker = makeRanker(entries, counts: counts)
        XCTAssertEqual(words(ranker, fit: true), fitted)
        XCTAssertEqual(words(ranker, fit: false), plain)
        XCTAssertEqual(words(ranker, fit: false), plain)
    }
}
