import XCTest

final class KeyAlternatesTests: XCTestCase {

    private func key(_ label: String) -> Key {
        SwipeLexicon.characterKeys(in: KeyboardLayouts.grid(language: .khmer, page: .normal))
            .first { $0.label == label }!
    }

    func testSubLabelComesFirstSoHoldAndReleaseIsUnchanged() {
        XCTAssertEqual(KeyAlternates.items(for: key("ល")).first, "ឡ")
        XCTAssertEqual(KeyAlternates.items(for: key("ល")), ["ឡ", "៖"])
    }

    func testOnlyKeysHidingKhmerCharactersGetTheDot() {
        XCTAssertTrue(key("ផ").holdsMoreCharacters)
        XCTAssertFalse(key("ក").holdsMoreCharacters)
        // A digit key whose popup only adds the Latin digit.
        XCTAssertFalse(Key(label: "១", subLabel: "!", alternates: ["1"], action: .character("១")).holdsMoreCharacters)
        // English accents.
        XCTAssertFalse(Key(label: "e", alternates: ["é", "è"], action: .character("e")).holdsMoreCharacters)
    }

    func testKeysWithoutAlternatesOfferOnlyTheSubLabel() {
        XCTAssertEqual(KeyAlternates.items(for: key("ក")), ["គ"])
    }

    func testIndexSplitsThePopupEvenly() {
        XCTAssertEqual(KeyAlternates.index(forX: 0, width: 300, count: 3), 0)
        XCTAssertEqual(KeyAlternates.index(forX: 99, width: 300, count: 3), 0)
        XCTAssertEqual(KeyAlternates.index(forX: 101, width: 300, count: 3), 1)
        XCTAssertEqual(KeyAlternates.index(forX: 299, width: 300, count: 3), 2)
    }

    func testTheRightEdgePicksTheLastItemRatherThanOverflowing() {
        XCTAssertEqual(KeyAlternates.index(forX: 300, width: 300, count: 3), 2)
    }

    func testPointsOutsideThePopupSelectNothing() {
        // A wandering touch must commit nothing, not the nearest item.
        XCTAssertNil(KeyAlternates.index(forX: -1, width: 300, count: 3))
        XCTAssertNil(KeyAlternates.index(forX: 301, width: 300, count: 3))
        XCTAssertNil(KeyAlternates.index(forX: 10, width: 300, count: 0))
    }
}

extension KeyAlternatesTests {

    func testPopupGrowsRightwardsWithItemZeroUnderTheKey() {
        let p = KeyAlternates.layout(keyMidX: 60, itemWidth: 40, width: 120, containerWidth: 402)
        XCTAssertFalse(p.reversed)
        XCTAssertEqual(p.originX, 40, accuracy: 0.001)   // 60 - 40/2
    }

    func testPopupFlipsAtTheRightEdgeSoItemZeroStaysUnderTheKey() {
        // ល sits near the right edge: sliding the popup left would put a
        // different item under the finger, so it must flip instead.
        let p = KeyAlternates.layout(keyMidX: 359, itemWidth: 40, width: 120, containerWidth: 402)
        XCTAssertTrue(p.reversed)
        XCTAssertEqual(p.originX, 259, accuracy: 0.001)  // 359 + 20 - 120
        // The finger is at 359, i.e. x = 100 within the popup → item 0.
        XCTAssertEqual(KeyAlternates.index(forX: 359 - p.originX, width: 120, count: 3, reversed: true), 0)
    }

    func testReversedIndexMirrorsPosition() {
        XCTAssertEqual(KeyAlternates.index(forX: 10, width: 120, count: 3, reversed: true), 2)
        XCTAssertEqual(KeyAlternates.index(forX: 50, width: 120, count: 3, reversed: true), 1)
    }
}

extension KeyAlternatesTests {

    private func englishKey(_ label: String, page: KeyboardPage = .normal) -> Key {
        KeyboardLayouts.grid(language: .english, page: page).joined().first { $0.label == label }!
    }

    func testHoldingALetterOffersItsAccentsAfterTheLetterItself() {
        XCTAssertEqual(KeyAlternates.items(for: englishKey("e")),
                       ["e", "é", "è", "ê", "ë", "ę", "ė", "ē"])
        XCTAssertEqual(KeyAlternates.items(for: englishKey("c")), ["c", "ç", "ć", "č"])
    }

    func testShiftedLettersOfferCapitalAccents() {
        XCTAssertEqual(KeyAlternates.items(for: englishKey("E", page: .shift)).prefix(3),
                       ["E", "É", "È"])
        // ß has no everyday capital; it must not turn into "SS".
        XCTAssertEqual(KeyAlternates.items(for: englishKey("S", page: .shift)), ["S", "Ś", "Š"])
    }

    func testLettersWithoutAccentsHaveNoPopup() {
        XCTAssertEqual(KeyAlternates.items(for: englishKey("q")), [])
    }
}

extension KeyAlternatesTests {

    func testHoldingDollarOffersOtherCurrencies() {
        let key = SwipeLexicon.characterKeys(in: KeyboardLayouts.grid(language: .english, page: .symbol))
            .first { $0.label == "$" }!
        XCTAssertEqual(KeyAlternates.items(for: key).first, "$")
        XCTAssertTrue(KeyAlternates.items(for: key).contains("៛"))
    }
}
