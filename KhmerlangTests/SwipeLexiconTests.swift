import XCTest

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
        // 27 Khmer character keys (10 + 9 + 8) plus the ។ key on the bottom row.
        XCTAssertEqual(keys.count, 28)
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

    func testWordsWithUnreachableCharactersAreRejected() {
        // ើ is on no page of this keyboard (see the spec's layout-gap section).
        XCTAssertNil(khmer.keySequence(of: "ជើង"))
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
}
