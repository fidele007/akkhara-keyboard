import XCTest
import SQLite3

final class SwipeLexiconTests: XCTestCase {

    private var khmer: SwipeLexicon { SwipeLexicon(grid: KeyboardLayouts.grid(language: .khmer, page: .normal)) }
    private var english: SwipeLexicon { SwipeLexicon(grid: KeyboardLayouts.grid(language: .english, page: .normal)) }

    // MARK: - Key identification

    func testOnlyCharacterKeysCount() {
        let grid = KeyboardLayouts.grid(language: .khmer, page: .normal)
        let keys = SwipeLexicon.characterKeys(in: grid)
        // The space bar has a non-empty label ("ខ្មែរ") and isSpecial == false,
        // so a label-based filter would wrongly include it.
        XCTAssertFalse(keys.contains { $0.action == .space }, "space bar must not be a character key")
        XCTAssertFalse(keys.contains { $0.isSpecial })
        XCTAssertFalse(keys.contains { $0.label == "១" }, "number row must not be swipeable")
        // 28 Khmer character keys (10 + 10 + 8) plus the ។ key on the bottom row.
        XCTAssertEqual(keys.count, 29)
    }

    func testKeyIndexIsRowMajorOrder() {
        let keys = SwipeLexicon.characterKeys(in: KeyboardLayouts.grid(language: .khmer, page: .normal))
        XCTAssertEqual(keys.first?.label, "ឆ")
        XCTAssertEqual(keys[10].label, "ា")   // first key of row 2
    }

    // MARK: - Character mapping

    func testMainAndSubLabelShareOneKeyIndex() {
        let lexicon = khmer
        XCTAssertEqual(lexicon.charToKey["ក"], lexicon.charToKey["គ"])
        XCTAssertEqual(lexicon.charToKey["ត"], lexicon.charToKey["ទ"])
        XCTAssertNotEqual(lexicon.charToKey["ក"], lexicon.charToKey["ត"])
    }

    func testMultiScalarSubLabelsMapAsOneTokenAndAreNeverSplit() {
        let lexicon = khmer
        // ាំ is U+17B6 U+17C6 and េះ is U+17C1 U+17C7 — each is ONE key, and
        // must win over matching its first scalar (ា / េ) as a separate key.
        XCTAssertNotNil(lexicon.charToKey["ាំ"])
        XCTAssertNotNil(lexicon.charToKey["េះ"])
        XCTAssertEqual(lexicon.keySequence(of: "ាំ")?.count, 1)
        XCTAssertEqual(lexicon.keySequence(of: "េះ")?.count, 1)
        XCTAssertEqual(lexicon.keySequence(of: "ាំ"), [lexicon.charToKey["ាំ"]!])
    }

    func testKeySequenceOfAKnownWord() {
        let lexicon = khmer
        // សួស្ដី = ស ួ ស ្ ដ ី — six keys.
        let keys = lexicon.keySequence(of: "សួស្ដី")
        XCTAssertEqual(keys?.count, 6)
        XCTAssertEqual(keys?[0], lexicon.charToKey["ស"])
        XCTAssertEqual(keys?[2], lexicon.charToKey["ស"])
    }

    func testAlternatesDecodeAsTheirHostKey() {
        let lexicon = khmer
        XCTAssertEqual(lexicon.charToKey["ោះ"], lexicon.charToKey["ើ"], "ើ / ោះ is its own key")
        XCTAssertNotEqual(lexicon.charToKey["ើ"], lexicon.charToKey["ល"])
        XCTAssertEqual(lexicon.charToKey["ៀ"], lexicon.charToKey["ផ"])
        XCTAssertEqual(lexicon.charToKey["៊"], lexicon.charToKey["់"])
        XCTAssertNotNil(lexicon.keySequence(of: "ជើង"))
        // The ុំ shortcut on ុ must not shorten ខ្ញុំ's path: it still ends ុ → ម.
        XCTAssertNil(lexicon.charToKey["ុំ"])
        XCTAssertEqual(lexicon.keySequence(of: "ខ្ញុំ")?.suffix(2),
                       [lexicon.charToKey["ុ"]!, lexicon.charToKey["ម"]!])
    }

    func testWordsWithUnreachableCharactersAreRejected() {
        // Latin letters are not on the Khmer grid at all.
        XCTAssertNil(khmer.keySequence(of: "កz"))
        XCTAssertNil(khmer.keySequence(of: ""))
    }

    func testEnglishKeySequenceIsTheCharacterSequence() {
        let lexicon = english
        let keys = lexicon.keySequence(of: "hello")
        XCTAssertEqual(keys?.count, 5)
        XCTAssertEqual(keys?[2], keys?[3], "the two l's are the same key")
    }

    // MARK: - Bucketed retrieval

    func testInsertedWordsAreRetrievableByTheirEndpointsAndLength() {
        var lexicon = khmer
        lexicon.insert(word: "សួស្ដី", count: 100)
        lexicon.insert(word: "ជើង", count: 50)   // unreachable, must be dropped

        let keys = lexicon.keySequence(of: "សួស្ដី")!
        let hits = lexicon.candidates(firstKeys: [keys.first!],
                                      lastKeys: [keys.last!],
                                      lengths: keys.count...keys.count)
        XCTAssertEqual(hits.map(\.word), ["សួស្ដី"])
        XCTAssertEqual(hits.first?.count, 100)
    }

    func testCandidatesMissOnWrongEndpointsOrLength() {
        var lexicon = khmer
        lexicon.insert(word: "សួស្ដី", count: 100)
        let keys = lexicon.keySequence(of: "សួស្ដី")!
        XCTAssertTrue(lexicon.candidates(firstKeys: [keys.first!], lastKeys: [keys.last!],
                                         lengths: 99...99).isEmpty)
        XCTAssertTrue(lexicon.candidates(firstKeys: [99], lastKeys: [keys.last!],
                                         lengths: keys.count...keys.count).isEmpty)
    }

    func testCandidatesUnionsEveryRequestedBucket() {
        var lexicon = english
        lexicon.insert(word: "cat", count: 10)
        lexicon.insert(word: "cot", count: 5)
        let c = lexicon.charToKey["c"]!, t = lexicon.charToKey["t"]!
        let hits = lexicon.candidates(firstKeys: [c], lastKeys: [t], lengths: 3...3)
        XCTAssertEqual(Set(hits.map(\.word)), ["cat", "cot"])
    }

    func testContainsFindsOnlyWordsInserted() {
        var lexicon = english
        lexicon.insert(word: "cat", count: 10)
        XCTAssertTrue(lexicon.contains("cat"))
        XCTAssertFalse(lexicon.contains("cot"))   // same bucket, different word
        XCTAssertFalse(lexicon.contains("€"))     // no key for it
    }

    // MARK: - The real lexicon

    /// Coverage over the SHIPPED dictionary, not a handful of fixtures.
    ///
    /// The spec's 82.4% figure was measured in Python; this asserts the Swift
    /// mapping agrees. Without it, a charToKey bug would silently shrink the
    /// set of swipeable words with every other test still green. Reads the
    /// database by path, the same trick KeyboardLogicTests uses to reach a
    /// file the test target cannot import.
    func testCoverageOverTheShippedDictionaryMatchesTheSpec() throws {
        let path = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()      // AkkharaKeyboardTests/
            .deletingLastPathComponent()      // repo root
            .appendingPathComponent("AkkharaKeyboardExtension/akkhara.sqlite")

        var db: OpaquePointer?
        try XCTSkipUnless(sqlite3_open_v2(path.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
                          "akkhara.sqlite not readable at \(path.path)")
        defer { sqlite3_close(db) }

        var stmt: OpaquePointer?
        let sql = "SELECT keyword FROM ngram WHERE gram = 1 AND lang = 0 AND keyword != '<s>'"
        XCTAssertEqual(sqlite3_prepare_v2(db, sql, -1, &stmt, nil), SQLITE_OK)
        defer { sqlite3_finalize(stmt) }

        let lexicon = khmer
        var total = 0, covered = 0
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let raw = sqlite3_column_text(stmt, 0) else { continue }
            total += 1
            if lexicon.keySequence(of: String(cString: raw)) != nil { covered += 1 }
        }

        XCTAssertEqual(total, 23128, "the shipped dictionary changed size")
        let percent = Double(covered) / Double(total) * 100
        print("swipe coverage over the shipped Khmer lexicon: \(covered)/\(total) = \(percent)%")
        XCTAssertGreaterThan(percent, 99.0,
                             "swipe coverage regressed below 99% of the shipped lexicon")
    }

    /// Every Khmer character that appears in the shipped dictionary must be
    /// typeable somewhere on the Khmer layouts — the NiDA repertoire, not a
    /// subset. Before alternates existed, 18 characters (\u{17BE}, \u{17C0}, \u{17D0} \u{2026}) were on no
    /// page at all, so 3,642 words could not be typed by any means.
    func testEveryKhmerCharacterInTheLexiconIsTypeable() throws {
        let path = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AkkharaKeyboardExtension/akkhara.sqlite")
        var db: OpaquePointer?
        try XCTSkipUnless(sqlite3_open_v2(path.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
                          "akkhara.sqlite not readable")
        defer { sqlite3_close(db) }

        var reachable = Set<Unicode.Scalar>()
        for page in [KeyboardPage.normal, .shift, .symbol, .symbolShift] {
            for key in KeyboardLayouts.grid(language: .khmer, page: page).flatMap({ $0 }) {
                for text in [key.label, key.subLabel].compactMap({ $0 }) + key.alternates {
                    reachable.formUnion(text.unicodeScalars)
                }
            }
        }

        var stmt: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, "SELECT keyword FROM ngram WHERE gram = 1 AND lang = 0", -1, &stmt, nil), SQLITE_OK)
        defer { sqlite3_finalize(stmt) }
        var missing: [Unicode.Scalar: Int] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let raw = sqlite3_column_text(stmt, 0) else { continue }
            // Scalars, not Characters: a Swift Character is a grapheme
            // cluster, so \u{1780}\u{17B6} would count as one unit and hide the mark.
            for scalar in Set(String(cString: raw).unicodeScalars)
            where (0x1780...0x17FF).contains(scalar.value) && !reachable.contains(scalar) {
                missing[scalar, default: 0] += 1
            }
        }
        let report = missing.sorted { $0.value > $1.value }
            .map { "\($0.key) U+\(String(format: "%04X", $0.key.value)) in \($0.value) words" }
        XCTAssertTrue(missing.isEmpty, "Khmer characters reachable on no page:\n" + report.joined(separator: "\n"))
    }
}
