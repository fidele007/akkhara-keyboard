import XCTest
import SQLite3

final class KhmerAutocorrectTests: XCTestCase {

    // MARK: - Synthetic dictionary

    private let counts: [String: Int] = [
        "មាន": 5000, "មាត": 500, "ទៅ": 5000, "សួស្ដី": 3000, "សួ": 10,
        "ស្ដាប់": 800, "បរិមាណ": 400, "នៅ": 9000, "មា": 60, "ការ": 2000, "កាល": 2000,
    ]

    private func correction(_ segments: [(String, Bool)],
                            prevOne: String = "<s>", prevTwo: String = "<s>") -> (span: String, correction: String)? {
        KhmerAutocorrect.decide(analysis(segments, prevOne: prevOne, prevTwo: prevTwo))
    }

    private func correctedRun(_ segments: [(String, Bool)], bigrams: [String: Int] = [:], settled: Bool = false,
                              isKept: (String) -> Bool = { _ in false }) -> (span: String, correction: String)? {
        let all = segments.map { KhmerAutocorrect.Segment(text: $0.0, isUnknown: $0.1) }
        return KhmerAutocorrect.correctRun(run: segments.map(\.0).joined(), segments: all, settled: settled,
                                           isKept: isKept) { _, prefix, next in
            analysis(prefix.map { ($0.text, $0.isUnknown) }, next: next, bigrams: bigrams)
        }
    }

    private func analysis(_ segments: [(String, Bool)],
                          prevOne: String = "<s>", prevTwo: String = "<s>",
                          next: String? = nil, bigrams: [String: Int] = [:]) -> KhmerAutocorrect.Analysis? {
        let tree = BKTree()
        for word in counts.keys.sorted() { tree.add(word, other: "") }
        let folded = Set(counts.keys.map(KhmerAutocorrect.fold))
        var unigrams = counts
        unigrams["<s>"] = 100_000
        return KhmerAutocorrect.analyze(
            run: segments.map(\.0).joined(),
            segments: segments.map { KhmerAutocorrect.Segment(text: $0.0, isUnknown: $0.1) },
            prevOne: prevOne, prevTwo: prevTwo, next: next, maxWordScalars: 24,
            isVariantOfKnown: { folded.contains($0) },
            search: { query in
                tree.search(Array(query.unicodeScalars), tolerance: KhmerAutocorrect.searchTolerance)
                    .map { ($0.word, $0.distance) }
            },
            ngramCounts: { keys, gram in
                (gram == 1 ? unigrams : gram == 2 ? bigrams : [:]).filter { keys.contains($0.key) }
            })
    }

    // MARK: - Known misspellings

    private func standardized(_ segments: [(String, Bool)], settled: Bool = false) -> String {
        KhmerAutocorrect.standardize(run: segments.map(\.0).joined(),
                                     segments: segments.map { .init(text: $0.0, isUnknown: $0.1) },
                                     settled: settled).run
    }

    func testKnownMisspellingIsStandardizedAsWholeWord() {
        XCTAssertEqual(standardized([("ទៅ", false), ("សំរាប់", false)]), "ទៅសម្រាប់")
        // Anywhere in the run, not just at its end: Khmer is seldom spaced.
        XCTAssertEqual(standardized([("ធ្វើ", false), ("អោយ", false), ("គេ", false)]), "ធ្វើឱ្យគេ")
        // Part of a longer word, not the word itself.
        XCTAssertEqual(standardized([("ចំនាយល", true)]), "ចំនាយល")
        // As you type, only once a whole segment follows.
        XCTAssertEqual(standardized([("ធ្វើ", false), ("អោយ", false), ("គេ", false)], settled: true), "ធ្វើអោយគេ")
        XCTAssertEqual(standardized([("អោយ", false), ("គេ", false), ("ប", false)], settled: true), "ឱ្យគេប")
        // Typed on into the standard form (ដុល្លា|រក of ដុល្លារក្នុង): left alone.
        XCTAssertEqual(standardized([("ដុល្លា", false), ("រក", false), ("ន", false)], settled: true), "ដុល្លារកន")
    }

    // MARK: - Left as typed

    func testCorrectlyTypedWordIsLeftAlone() {
        XCTAssertNil(analysis([("ទៅ", false), ("មាន", false)]))
    }

    func testValidSpellingVariantIsNeverCorrected() {
        // The dictionary spells it with ្ដ; ្ត is correct too.
        XCTAssertNil(analysis([("ស្តាប់", true)]))
    }

    func testEvenlySplitCorrectionIsLeftAlone() {
        // កា + រ or កា + ល: equally likely, so nothing is safe to apply.
        XCTAssertNil(correction([("កា", true)]))
    }

    func testOneScalarSpanIsTooShort() {
        XCTAssertNil(correction([("ម", true)]))
    }

    func testUnknownCompoundIsNotTruncatedToAKnownWord() {
        // អ|បរិមាណ is an unknown word ending in a known one, not a typo.
        XCTAssertNil(correction([("អ", true), ("បរិមាណ", false)]))
    }

    func testChunkStartingWithAVowelSignIsNeverAWordAlone() {
        // ាន can't be a word: it's judged with ការ before it, never alone
        // as មាន missing its consonant.
        let candidates = analysis([("ការ", false), ("ាន", true)])?.candidates ?? []
        XCTAssertFalse(candidates.contains { $0.span == "ាន" })
        XCTAssertNotEqual(correction([("ការ", false), ("ាន", true)])?.correction, "មាន")
    }

    // MARK: - Corrected

    func testAdjacentKeyTypoIsFixed() {
        // ម sits next to ន on the Khmer layout.
        let result = correction([("មាម", true)])
        XCTAssertEqual(result?.span, "មាម")
        XCTAssertEqual(result?.correction, "មាន")
    }

    func testTypoSplitBySegmenterIsFixedAcrossTheWholeWord() {
        // A dropped coeng: the segmenter peels off សួ, leaving សដី unknown.
        let result = correction([("សួ", false), ("សដី", true)])
        XCTAssertEqual(result?.span, "សួសដី")
        XCTAssertEqual(result?.correction, "សួស្ដី")
    }

    func testVowelTypedAsTwoScalarsIsFixed() {
        let result = correction([("ទេា", true)])
        XCTAssertEqual(result?.span, "ទេា")
        XCTAssertEqual(result?.correction, "ទៅ")
    }

    // MARK: - Whole run

    func testTypoInsideTheRunIsFixed() {
        // Space comes after ទៅ, a word after the typo; មាន ទៅ is a common
        // pair, which settles it over កាល (ម and ក are NiDA neighbours).
        let result = correctedRun([("មាម", true), ("ទៅ", false)], bigrams: ["មាន ទៅ": 500])
        XCTAssertEqual(result?.span, "មាមទៅ")
        XCTAssertEqual(result?.correction, "មានទៅ")
    }

    func testTypoFarBackInTheRunIsLeftAlone() {
        // ទេា is four segments back, out of view: only មាម is fixed.
        let result = correctedRun([("ទេា", true), ("នៅ", false), ("ការ", false), ("មាម", true)])
        XCTAssertEqual(result?.span, "មាម")
        XCTAssertEqual(result?.correction, "មាន")
    }

    func testWordAfterTheTypoPicksTheCorrection() {
        // កា is as likely ការ as កាល, but កាល ពី is a common pair.
        XCTAssertNil(correctedRun([("កា", true), ("ពី", false)]))
        let result = correctedRun([("កា", true), ("ពី", false)], bigrams: ["កាល ពី": 500])
        XCTAssertEqual(result?.span, "កាពី")
        XCTAssertEqual(result?.correction, "កាលពី")
    }

    func testAsYouTypeWaitsForAWholeWordAfterTheTypo() {
        let pair = ["មាន ទៅ": 500]
        // ទៅ might still be the start of a longer word: too soon.
        XCTAssertNil(correctedRun([("មាម", true), ("ទៅ", false)], bigrams: pair, settled: true))
        // ក is being typed after ទៅ: ទៅ is whole, មាម is fixed, ក is untouched.
        let result = correctedRun([("មាម", true), ("ទៅ", false), ("ក", false)], bigrams: pair, settled: true)
        XCTAssertEqual(result?.span, "មាមទៅក")
        XCTAssertEqual(result?.correction, "មានទៅក")
    }

    func testCorrectRunLeavesKeptSpansAlone() {
        let pair = ["មាន ទៅ": 500]
        XCTAssertNotNil(correctedRun([("មាម", true), ("ទៅ", false)], bigrams: pair))
        XCTAssertNil(correctedRun([("មាម", true), ("ទៅ", false)], bigrams: pair, isKept: { $0 == "មាម" }))
        XCTAssertNil(correctedRun([("ទៅ", false), ("មាន", false)]))
    }

    // MARK: - Learned slips

    func testSlipsAlignATypoWithItsWord() {
        func slips(_ typed: String, _ intended: String) -> [KhmerAutocorrect.Slip] {
            KhmerAutocorrect.slips(typed: Array(typed.unicodeScalars), intended: Array(intended.unicodeScalars))
        }
        XCTAssertEqual(slips("ភ្ញៀរ", "ភ្ញៀវ"), [.init(intended: "វ", typed: "រ")])
        XCTAssertEqual(slips("ធ៌ម", "ធម៌"), [.init(intended: "ម៌", typed: "៌ម")])
        XCTAssertEqual(slips("ការិយល័យ", "ការិយាល័យ"), [.init(intended: "ា", typed: "")])
        XCTAssertEqual(slips("ទៅ", "ទៅ"), [])
    }

    func testCommonSlipsPassTheGateAndRareOnesDont() {
        let model = KhmerAutocorrect.SlipModel(tsv: "ធ\tឋ\t2.0\nី\tិ\t2.0\n", table: Levenshtein.defaultTable)
        // One common slip costs less than an ordinary one.
        XCTAssertGreaterThan(model.channel(span: "សិទ្ឋិ", word: "សិទ្ធិ", editPenalty: 0.1), 0.1)
        // Two common slips: about two ordinary ones, under the gate.
        let two = model.channel(span: "សិទ្ឋិ", word: "សីទ្ធិ", editPenalty: 0.1)
        XCTAssertLessThan(log(two) / log(0.1), KhmerAutocorrect.Thresholds.shipped.slipGate)
        // Two slips, one of them never seen: editPenalty^3, over it.
        let rare = model.channel(span: "សិទ្ឋក", word: "សិទ្ធិ", editPenalty: 0.1)
        XCTAssertGreaterThan(log(rare) / log(0.1), KhmerAutocorrect.Thresholds.shipped.slipGate)
    }

    // MARK: - Mending

    private func mended(_ run: String, words: Set<String>) -> String {
        // A stand-in segmenter: one known piece when the window is a word.
        KhmerAutocorrect.mend(run) { [KhmerAutocorrect.Segment(text: $0, isUnknown: !words.contains($0))] }
    }

    func testMarksInTheWrongOrderAreMended() {
        XCTAssertEqual(mended("ប្រឆំាង", words: ["ប្រឆាំង"]), "ប្រឆាំង")
        XCTAssertEqual(mended("សមេ្តច", words: ["សម្តេច"]), "សម្តេច")   // vowel before its subscript
    }

    func testCanonicalEncodingsAreMended() {
        // The same glyphs either way, so it's mended even outside a word.
        XCTAssertEqual(mended("ប្រវត្តិសាស្រ្ត", words: []), "ប្រវត្តិសាស្ត្រ")
        XCTAssertEqual(mended("ស្ត្រី", words: []), "ស្ត្រី")
        XCTAssertTrue(KhmerAutocorrect.looksSame("តន្រ្តី", "តន្ត្រី"))
        XCTAssertEqual(mended("ឣភិវឌ្ឍ", words: []), "អភិវឌ្ឍ")   // deprecated ឣ
    }

    func testShifterTypedAfterTheVowelIsMended() {
        XCTAssertEqual(mended("ម្យា៉ង", words: ["ម្យ៉ាង"]), "ម្យ៉ាង")
        XCTAssertEqual(mended("មៃ៉", words: ["ម៉ៃ"]), "ម៉ៃ")
    }

    func testATypoOfAKnownMisspellingReachesTheStandardForm() {
        // ដូល្លា is one slip from ដុល្លា, which stands for ដុល្លារ.
        let analysis = KhmerAutocorrect.analyze(
            run: "ដូល្លា", segments: [.init(text: "ដូល្លា", isUnknown: true)], prevOne: "<s>", prevTwo: "<s>",
            maxWordScalars: 24, isVariantOfKnown: { _ in false },
            search: { _ in [(word: "ដុល្លា", distance: 1)] },
            ngramCounts: { _, gram in gram == 1 ? ["ដុល្លារ": 4000, "<s>": 100_000] : [:] })
        XCTAssertEqual(analysis?.candidates.map(\.word), ["ដុល្លារ"])
    }

    func testSpellingsTheDictionariesRejectAreStandardized() {
        XCTAssertEqual(standardized([("អោយ", false)]), "ឱ្យ")
        XCTAssertEqual(standardized([("ថ្ងៃ", false), ("ច័ន្ទ", false)]), "ថ្ងៃចន្ទ")
    }

    func testMendThatMakesNoWordIsLeftAsTyped() {
        // ស dropped from មាស្រុក: moving ា after ្រ gives no word.
        XCTAssertEqual(mended("មា្រុក", words: ["មាស្រុក"]), "មា្រុក")
        XCTAssertEqual(mended("ម៉្យាង", words: ["ម្យ៉ាង"]), "ម៉្យាង")   // a shifter may precede a subscript
    }

    func testMendsThatChangeNoGlyphLookTheSame() {
        XCTAssertTrue(KhmerAutocorrect.looksSame("ប្រឆំាង", "ប្រឆាំង"))
        XCTAssertFalse(KhmerAutocorrect.looksSame("សមេ្តច", "សម្តេច"))   // the vowel moves
        XCTAssertFalse(KhmerAutocorrect.looksSame("មាម", "មាន"))
    }

    func testChangeIsTheDifferingTail() {
        XCTAssertEqual(KhmerAutocorrect.change(from: "ទៅប្រឆំាង", to: "ទៅប្រឆាំង")?.span, "ំាង")
        XCTAssertNil(KhmerAutocorrect.change(from: "ទៅ", to: "ទៅ"))
    }

    func testBothSpellingsOfOyIsLeftAlone() {
        XCTAssertEqual(KhmerAutocorrect.fold("ឲ្យ"), KhmerAutocorrect.fold("ឱ្យ"))
    }

    // MARK: - Text rules

    func testWellFormedSyllables() {
        XCTAssertTrue(KhmerAutocorrect.isWellFormed("សួស្ដី"))
        XCTAssertTrue(KhmerAutocorrect.isWellFormed("ក្រុមៗ"))
        XCTAssertFalse(KhmerAutocorrect.isWellFormed("ទេា"))
        XCTAssertFalse(KhmerAutocorrect.isWellFormed("្ក"))
    }

    func testSpanMayNotCutAConsonantFromItsSubscript() {
        let run = Array("ល្មុត".unicodeScalars)
        XCTAssertTrue(KhmerAutocorrect.splitsSubscript(run, spanLength: 4))   // ្មុត
        XCTAssertTrue(KhmerAutocorrect.splitsSubscript(run, spanLength: 3))   // មុត
        XCTAssertFalse(KhmerAutocorrect.splitsSubscript(run, spanLength: 5))
    }

    // MARK: - Parity with the offline gate

    /// The shipped whole-run correction must match compare_khmer_autocorrect.py on real
    /// dictionary cases (KhmerAutocorrectParity.json, written by its
    /// --export-parity), or the script's error rates don't describe the
    /// keyboard. Segmentations come from the fixture; the rest runs for real.
    func testMatchesTheOfflineGateOnTheShippedDictionary() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let fixture = root.appendingPathComponent("AkkharaKeyboardTests/KhmerAutocorrectParity.json")
        let database = root.appendingPathComponent("AkkharaKeyboardExtension/akkhara.sqlite")
        var db: OpaquePointer?
        try XCTSkipUnless(sqlite3_open_v2(database.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
                          "akkhara.sqlite not readable at \(database.path)")
        defer { sqlite3_close(db) }

        var grams: [Int32: [String: Int]] = [1: [:], 2: [:], 3: [:]]
        var stmt: OpaquePointer?
        sqlite3_prepare_v2(db, "SELECT keyword, count, gram FROM ngram WHERE lang = 0", -1, &stmt, nil)
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let keyword = sqlite3_column_text(stmt, 0).map({ String(cString: $0) }) else { continue }
            grams[sqlite3_column_int(stmt, 2), default: [:]][keyword] = Int(sqlite3_column_int(stmt, 1))
        }
        sqlite3_finalize(stmt)
        let words = grams[1, default: [:]].keys.filter { $0 != "<s>" }
        let tree = BKTree()
        for word in words { tree.add(word, other: "") }
        // As AkkharaCorrector: KhmerWords.txt joins the known spellings.
        let extra = try String(contentsOf: root.appendingPathComponent("AkkharaKeyboardExtension/KhmerWords.txt"),
                               encoding: .utf8).split(separator: "\n").map(String.init)
        let folded = Set((words + extra).map(KhmerAutocorrect.fold))
        let slips = KhmerAutocorrect.SlipModel(
            tsv: try String(contentsOf: root.appendingPathComponent("AkkharaKeyboardExtension/KhmerSlips.tsv"), encoding: .utf8),
            table: Levenshtein.defaultTable)
        let maxWordScalars = min(words.map { $0.unicodeScalars.count }.max() ?? 1, 24)

        struct Case: Decodable {
            let run, prevOne, prevTwo: String
            /// The segmentations of the mend windows, and of the mended run.
            let windows: [String: [[Segment]]]
            let segments: [[Segment]]
            let corrected: String
            /// As corrected while typing (correctRun settled), the last
            /// segment being the word typed.
            let settledCorrected: String
            enum Segment: Decodable {
                case text(String), unknown(Bool)
                init(from decoder: Decoder) throws {
                    let value = try decoder.singleValueContainer()
                    if let flag = try? value.decode(Bool.self) { self = .unknown(flag) }
                    else { self = .text(try value.decode(String.self)) }
                }
            }
        }
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: fixture))
        XCTAssertGreaterThan(cases.count, 100)
        var mismatches = 0
        func decode(_ pairs: [[Case.Segment]]) -> [KhmerAutocorrect.Segment] {
            pairs.map { pair in
                guard case .text(let text) = pair[0], case .unknown(let unknown) = pair[1] else {
                    fatalError("malformed fixture segment")
                }
                return KhmerAutocorrect.Segment(text: text, isUnknown: unknown)
            }
        }
        for c in cases {
            let mended = KhmerAutocorrect.mend(c.run) { window in
                guard let pairs = c.windows[window] else {
                    XCTFail("\(c.run): mend looked at \(window), which the script didn't")
                    return []
                }
                return decode(pairs)
            }
            for (settled, expected) in [(false, c.corrected), (true, c.settledCorrected)] {
                let (standard, segments) = KhmerAutocorrect.standardize(run: mended, segments: decode(c.segments),
                                                                        settled: settled)
                let result = KhmerAutocorrect.correctRun(run: standard, segments: segments, settled: settled,
                                                         slips: slips, isKept: { _ in false }) { prefix, segments, next in
                    KhmerAutocorrect.analyze(
                        run: prefix, segments: segments, prevOne: c.prevOne, prevTwo: c.prevTwo, next: next,
                        maxWordScalars: maxWordScalars,
                        isVariantOfKnown: { folded.contains($0) },
                        search: { query in
                            tree.search(Array(query.unicodeScalars), tolerance: KhmerAutocorrect.searchTolerance)
                                .map { ($0.word, $0.distance) }
                        },
                        ngramCounts: { keys, gram in
                            let table = grams[gram, default: [:]]
                            return Dictionary(uniqueKeysWithValues: keys.compactMap { key in table[key].map { (key, $0) } })
                        })
                }
                let scalars = Array(standard.unicodeScalars)
                let corrected = result.map {
                    String(String.UnicodeScalarView(scalars.dropLast($0.span.unicodeScalars.count))) + $0.correction
                } ?? standard
                if corrected != expected {
                    mismatches += 1
                    if mismatches <= 10 {
                        XCTFail("\(c.run)\(settled ? " (as you type)" : ""): expected \(expected), got \(corrected)")
                    }
                }
            }
        }
        XCTAssertEqual(mismatches, 0, "of \(cases.count) cases")
    }
}
