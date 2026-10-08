import XCTest

final class LatinRankerTests: XCTestCase {

    private func typos(_ typed: String, _ word: String) -> Int {
        Levenshtein.typoDistance(Array(typed.unicodeScalars), Array(word.unicodeScalars))
    }

    func testSwappedNeighboursAreOneTypo() {
        XCTAssertEqual(typos("teh", "the"), 1)
        XCTAssertEqual(typos("becuase", "because"), 1)
        XCTAssertEqual(typos("sfill", "still"), 1, "f and t are neighbouring keys")
        XCTAssertEqual(typos("sfill", "will"), 2)
        XCTAssertEqual(typos("still", "still"), 0)
    }

    func testOneTypoBeatsACommonerWordTwoTyposAway() {
        let counts = ["<s>": 1_000_000, "will": 20_000, "still": 4_000]
        let ranked = LatinRanker.rank("sfill", words: ["will", "still"], prevOne: "<s>", prevTwo: "<s>",
                                        counts: counts)
        XCTAssertEqual(ranked.map(\.word), ["still", "will"])
    }

    func testContextIsNormalisedByItsOwnCount() {
        // "still" follows "am" a tenth of the time, which beats "fill"'s
        // higher overall frequency; both are one typo from "sfill".
        let counts = ["<s>": 1_000_000, "am": 1_000, "am still": 100, "still": 4_000, "fill": 50_000]
        let ranked = LatinRanker.rank("sfill", words: ["fill", "still"], prevOne: "i", prevTwo: "am",
                                        counts: counts)
        XCTAssertEqual(ranked.map(\.word), ["still", "fill"])
    }

    func testSameLengthWinsBetweenEquallyCloseWords() {
        // "still" and "fill" are both one typo from "sfill"; "fill" is
        // commoner, but "still" has the typed word's length.
        let counts = ["<s>": 1_000_000, "still": 4_000, "fill": 6_000]
        let ranked = LatinRanker.rank("sfill", words: ["fill", "still"], prevOne: "<s>", prevTwo: "<s>",
                                        counts: counts)
        XCTAssertEqual(ranked.map(\.word), ["still", "fill"])
    }

    func testTheTypedWordLeadsWhenItIsAWord() {
        let counts = ["<s>": 1_000_000, "for": 50_000, "form": 1_000]
        let ranked = LatinRanker.rank("form", words: ["for", "form"], prevOne: "<s>", prevTwo: "<s>",
                                        counts: counts)
        XCTAssertEqual(ranked.first?.word, "form")
    }

    // MARK: - Shipped dictionary

    private static let dictionary: AkkharaDictionary? = {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AkkharaKeyboardExtension/akkhara.sqlite").path
        return AkkharaDictionary(path: path)
    }()

    private static let tree: BKTree = {
        let tree = BKTree()
        dictionary?.forEachUnigram(lang: AkkharaDictionary.langEnglish) { word, _, _ in tree.add(word, other: "") }
        return tree
    }()

    /// The best correction of `typed` after `prevOne prevTwo`, searched and
    /// ranked as AkkharaCorrector.englishCorrections does.
    private func correct(_ typed: String, _ prevOne: String = "<s>", _ prevTwo: String = "<s>") throws -> String? {
        let dictionary = try XCTUnwrap(Self.dictionary)
        let maxTypos = typed.unicodeScalars.count <= 4 ? 1 : 2
        let words = Array(Set(Self.tree.search(Array(typed.unicodeScalars), tolerance: 2).map(\.word)))
        let counts = dictionary.counts(for: LatinRanker.keys(for: words, prevOne: prevOne, prevTwo: prevTwo),
                                       lang: AkkharaDictionary.langEnglish)
        return LatinRanker.rank(typed, words: words, prevOne: prevOne, prevTwo: prevTwo, counts: counts)
            .first { $0.typos <= maxTypos }?.word
    }

    func testCommonTyposOverTheShippedDictionary() throws {
        XCTAssertEqual(try correct("sfill"), "still")
        XCTAssertEqual(try correct("sfill", "<s>", "i"), "still")
        XCTAssertEqual(try correct("sfill", "i", "am"), "still")
        XCTAssertEqual(try correct("corrext", "<s>", "auto-"), "correct")
        XCTAssertEqual(try correct("teh"), "the")
        XCTAssertEqual(try correct("thsi"), "this")
        XCTAssertEqual(try correct("becuase"), "because")
        XCTAssertEqual(try correct("tbjnk", "<s>", "you"), "think")
        XCTAssertEqual(try correct("wirk", "to", "go"), "work")
    }

    func testAnUnfinishedWordBeatsACommonWordTwoTyposAway() {
        // implem is two typos from simple, but only the start of implement.
        let counts = ["<s>": 1_000_000, "simple": 500, "implement": 10]
        let ranked = LatinRanker.rank("implem", words: ["simple", "implement"], prevOne: "<s>", prevTwo: "<s>",
                                        counts: counts)
        XCTAssertEqual(ranked.map(\.word), ["implement", "simple"])
        XCTAssertEqual(ranked.first?.typos, 0)
    }

    // MARK: - Taps

    /// QWERTY key centres in key widths, rows 1.37 widths apart.
    private static let qwerty: [Unicode.Scalar: CGPoint] = {
        var centres: [Unicode.Scalar: CGPoint] = [:]
        for (row, (keys, offset)) in [("qwertyuiop", 0.0), ("asdfghjkl", 0.5), ("zxcvbnm", 1.5)].enumerated() {
            for (i, key) in keys.unicodeScalars.enumerated() {
                centres[key] = CGPoint(x: offset + Double(i) + 0.5, y: Double(row) * 1.37)
            }
        }
        return centres
    }()

    /// Taps for `typed`: on each key's centre, but `offsets` moved by (dx, dy).
    private func taps(_ typed: String, _ offsets: [Int: CGVector] = [:]) -> LatinRanker.Taps {
        let points = typed.unicodeScalars.enumerated().map { i, key in
            Self.qwerty[key].map { CGPoint(x: $0.x + (offsets[i]?.dx ?? 0), y: $0.y + (offsets[i]?.dy ?? 0)) } ?? .zero
        }
        return LatinRanker.Taps(points: points, centres: Self.qwerty, pitch: 1)
    }

    func testATapOnTheEdgeOfAKeyMakesItsNeighbourLikely() {
        let typed = Array("tesy".unicodeScalars), test = Array("test".unicodeScalars)
        // y tapped on its edge next to t: as likely as not meant for t.
        let edge = LatinRanker.tapChannel(typed: typed, word: test, taps: taps("tesy", [3: CGVector(dx: -0.45, dy: 0)]))
        // y tapped dead centre: t is unlikely, below the flat one-typo weight.
        let centre = LatinRanker.tapChannel(typed: typed, word: test, taps: taps("tesy"))
        XCTAssertGreaterThan(edge, 0.5)
        XCTAssertLessThan(centre, LatinRanker.weightPerTypo)
        // Other slips cost the flat weight: a dropped letter.
        XCTAssertEqual(LatinRanker.tapChannel(typed: Array("tst".unicodeScalars), word: test, taps: taps("tst")),
                       LatinRanker.weightPerTypo, accuracy: 1e-9)
    }

    func testTapsSettleTesyAsTest() throws {
        let dictionary = try XCTUnwrap(Self.dictionary)
        func correct(_ taps: LatinRanker.Taps?) -> String? {
            LatinRanker.corrections(dictionary: dictionary, tree: Self.tree, misspelling: "tesy",
                                    lang: AkkharaDictionary.langEnglish, tolerance: 2, maxTypos: 2,
                                    margin: LatinRanker.autocorrectMargin, prevOne: "should", prevTwo: "i",
                                    isStartSentence: false, specialCases: [:], taps: taps).first
        }
        // Letters alone: test barely ahead of they, so left as typed.
        XCTAssertEqual(correct(nil), "tesy")
        // y hit near t: test.
        XCTAssertEqual(correct(taps("tesy", [3: CGVector(dx: -0.4, dy: 0)])), "test")
    }

    func testImplementIsOfferedForImplem() throws {
        let dictionary = try XCTUnwrap(Self.dictionary)
        let words = LatinRanker.corrections(dictionary: dictionary, tree: Self.tree, misspelling: "implem",
                                            lang: AkkharaDictionary.langEnglish, tolerance: 3,
                                            prevOne: "we", prevTwo: "already", isStartSentence: false,
                                            specialCases: [:])
        XCTAssertEqual(words.first, "implement")
    }
}
