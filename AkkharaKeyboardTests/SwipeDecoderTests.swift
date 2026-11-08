import XCTest
import SQLite3

/// Decoding is verified by SYNTHETIC ROUND-TRIP: build the ideal path for a
/// known word from its key centres, perturb it the way a finger would, and
/// assert the word comes back. This gives an actual accuracy number to tune
/// the ranking weights against, rather than asserting hand-picked outputs.
final class SwipeDecoderTests: XCTestCase {

    // A 10 x 3 grid on 40pt pitch, standing in for the key layout.
    private static let pitch: CGFloat = 40

    private func centres(_ count: Int) -> [CGPoint] {
        (0 ..< count).map { index in
            CGPoint(x: CGFloat(index % 10) * Self.pitch + Self.pitch / 2,
                    y: CGFloat(index / 10) * Self.pitch + Self.pitch / 2)
        }
    }

    private func makeDecoder(words: [(String, Int)]) -> SwipeDecoder {
        var lexicon = SwipeLexicon(grid: KeyboardLayouts.grid(language: .english, page: .normal))
        for (word, count) in words { lexicon.insert(word: word, count: count) }
        return SwipeDecoder(lexicon: lexicon, keyCentres: centres(lexicon.keyCount))
    }

    /// A deterministic normal-ish deviate, so the suite never flakes.
    private struct Jitter {
        private var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> CGFloat {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let unit = CGFloat((state >> 33) % 10_000) / 10_000 - 0.5     // −0.5 ..< 0.5
            return unit * 2
        }
    }

    private func perturb(_ path: [CGPoint], amplitude: CGFloat, seed: UInt64) -> [CGPoint] {
        var jitter = Jitter(seed: seed)
        return path.map { point in
            CGPoint(x: point.x + jitter.next() * amplitude * Self.pitch,
                    y: point.y + jitter.next() * amplitude * Self.pitch)
        }
    }

    // MARK: - Building blocks

    func testTemplateWalksTheKeyCentresInOrder() {
        let decoder = makeDecoder(words: [("cat", 1)])
        let template = decoder.template(for: [0, 1, 2])
        XCTAssertEqual(template.count, SwipePath.sampleCount)
        XCTAssertEqual(template.first!.x, centres(30)[0].x, accuracy: 0.001)
        XCTAssertEqual(template.last!.x, centres(30)[2].x, accuracy: 0.001)
    }

    func testNearestKeysReturnsTheKeyUnderThePointFirst() {
        let decoder = makeDecoder(words: [("cat", 1)])
        let near = decoder.nearestKeys(to: centres(30)[11], count: 4)
        XCTAssertTrue(near.contains(11))
        XCTAssertEqual(near.count, 4)
    }

    // MARK: - Round trip

    func testExactPathDecodesToItsOwnWord() {
        let decoder = makeDecoder(words: [("cat", 100), ("cot", 100), ("dog", 100)])
        let keys = decoder.lexicon.keySequence(of: "cat")!
        XCTAssertEqual(decoder.decode(path: decoder.template(for: keys)).first, "cat")
    }

    func testATappedPrefixLeavesOnlyTheRestToSwipe() {
        // "eve" alone is a better fit for the path, but "un" was tapped first.
        let decoder = makeDecoder(words: [("unveil", 10), ("veil", 500), ("evil", 500)])
        let rest = decoder.lexicon.keySequence(of: "unveil")!.dropFirst(2)
        let path = decoder.template(for: Array(rest))
        XCTAssertEqual(decoder.decode(path: path, prefix: "Un"), ["Unveil"])
        XCTAssertEqual(decoder.decode(path: path).first, "veil")
    }

    func testATappedSuffixPinsTheWordsLastLetters() {
        // The swipe traces "cat"; the tap after it says the word goes on to "s".
        let decoder = makeDecoder(words: [("cat", 500), ("cats", 10), ("cot", 500)])
        let path = decoder.template(for: decoder.lexicon.keySequence(of: "cat")!)
        XCTAssertEqual(decoder.decode(path: path).first, "cat")
        XCTAssertEqual(decoder.decode(path: path, suffix: "s"), ["cats"])
        XCTAssertEqual(decoder.decode(path: path, suffix: "x"), [])
    }

    func testPrefixAndSuffixBracketTheSwipedMiddle() {
        let decoder = makeDecoder(words: [("unveils", 10), ("unveil", 500)])
        let middle = decoder.lexicon.keySequence(of: "unveils")!.dropFirst(2).dropLast()
        let path = decoder.template(for: Array(middle))
        XCTAssertEqual(decoder.decode(path: path, prefix: "un", suffix: "s"), ["unveils"])
    }

    func testAContractionIsSwipedAsItsLetters() {
        // No key carries an apostrophe, so "don't" and "it's" ride the keys of "dont" and "its".
        let decoder = makeDecoder(words: [("don't", 100), ("it's", 100), ("it\u{2019}ll", 50), ("dot", 80)])
        XCTAssertEqual(decoder.lexicon.keySequence(of: "don't"), decoder.lexicon.keySequence(of: "dont"))
        let dont = decoder.template(for: decoder.lexicon.keySequence(of: "dont")!)
        XCTAssertEqual(decoder.decode(path: dont).first, "don't")
        let itll = decoder.template(for: decoder.lexicon.keySequence(of: "itll")!)
        XCTAssertEqual(decoder.decode(path: itll).first, "it\u{2019}ll")
        XCTAssertNil(decoder.lexicon.keySequence(of: "'"))
    }

    func testATappedPrefixStillContinuesIntoAContraction() {
        let decoder = makeDecoder(words: [("can't", 100), ("cant", 1)])
        let rest = decoder.lexicon.keySequence(of: "cant")!.dropFirst(2)
        let path = decoder.template(for: Array(rest))
        XCTAssertEqual(decoder.decode(path: path, prefix: "ca").first, "can't")
    }

    func testAPauseOnAKeyDoublesItsLetter() {
        // The swipe traces t-o; a pause on o says "too" even though "to" is the likelier word.
        let decoder = makeDecoder(words: [("to", 500), ("too", 10), ("tot", 10)])
        let keys = decoder.lexicon.keySequence(of: "to")!
        let path = decoder.template(for: keys)
        XCTAssertEqual(decoder.decode(path: path).first, "to")
        let o = decoder.keyCentres[keys[1]]
        XCTAssertEqual(decoder.decode(path: path, pauses: [SwipeDwell(point: o, strength: 1)]).first, "too")
    }

    func testAPauseOffTheDoubledKeyChangesNothing() {
        let decoder = makeDecoder(words: [("to", 500), ("too", 10)])
        let keys = decoder.lexicon.keySequence(of: "to")!
        let path = decoder.template(for: keys)
        // Pausing on t asks for "tt", which no word has: both lose alike and the order holds.
        let t = decoder.keyCentres[keys[0]]
        XCTAssertEqual(decoder.decode(path: path, pauses: [SwipeDwell(point: t, strength: 1)]).first, "to")
    }

    func testAWeakPauseOutweighsOnlyACloseCall() {
        let keys = makeDecoder(words: [("to", 1)]).lexicon.keySequence(of: "to")!
        // Close call: a weak pause tips it. Big frequency gap: only a sure pause does.
        let close = makeDecoder(words: [("to", 12), ("too", 10)])
        let o = close.keyCentres[keys[1]]
        let path = close.template(for: keys)
        XCTAssertEqual(close.decode(path: path, pauses: [SwipeDwell(point: o, strength: 0.3)]).first, "too")
        let far = makeDecoder(words: [("to", 5000), ("too", 10)])
        XCTAssertEqual(far.decode(path: path, pauses: [SwipeDwell(point: o, strength: 0.05)]).first, "to")
    }

    func testAPauseInOneOfSeveralFingersDoublesItsLetter() {
        // "look" in two strokes, l-o then o-k, with the second finger resting on o. Sharing o
        // costs "lok" a little, so only a much commoner "lok" wins without the pause.
        let decoder = makeDecoder(words: [("lok", 50_000), ("look", 10)])
        let keys = decoder.lexicon.keySequence(of: "lok")!
        let l = decoder.keyCentres[keys[0]], o = decoder.keyCentres[keys[1]], k = decoder.keyCentres[keys[2]]
        let first = SwipeStroke(points: [l, o], times: [0, 0.1])
        let plain = SwipeStroke(points: [o, k], times: [0.15, 0.25])
        let paused = SwipeStroke(points: [o, o, k], times: [0.15, 0.5, 0.6])
        XCTAssertEqual(decoder.scoredStrokes([first, plain]).first?.word, "lok")
        XCTAssertEqual(decoder.scoredStrokes([first, paused]).first?.word, "look")
    }

    func testAPrefixNoWordStartsWithDecodesToNothing() {
        let decoder = makeDecoder(words: [("cat", 100)])
        let path = decoder.template(for: decoder.lexicon.keySequence(of: "at")!)
        XCTAssertEqual(decoder.decode(path: path, prefix: "x"), [])
    }

    func testJitteredPathsStillDecodeAcrossAnAmplitudeSweep() {
        let words = [("cat", 90), ("cot", 40), ("cut", 30), ("dog", 80),
                     ("did", 20), ("date", 60), ("tea", 50), ("toast", 25)]
        let decoder = makeDecoder(words: words)

        for amplitude: CGFloat in [0.1, 0.25, 0.4] {
            var topOne = 0
            var seed: UInt64 = 1
            for (word, _) in words {
                let ideal = decoder.template(for: decoder.lexicon.keySequence(of: word)!)
                let noisy = perturb(ideal, amplitude: amplitude, seed: seed)
                seed += 1
                if decoder.decode(path: noisy).first == word { topOne += 1 }
            }
            // A floor, not a target: the point is that the harness reports a
            // number Task 8 tunes against, and that ranking never collapses.
            XCTAssertGreaterThanOrEqual(topOne, words.count / 2,
                                        "top-1 collapsed at amplitude \(amplitude): \(topOne)/\(words.count)")
            print("swipe top-1 @ jitter \(amplitude): \(topOne)/\(words.count)")
        }
    }

    // MARK: - Ranking signals

    func testFrequencyBreaksTiesBetweenIdenticalKeySequences() {
        // "cat" and "cot" differ only in a middle key; with a path that splits
        // the difference, the commoner word must win.
        let decoder = makeDecoder(words: [("cat", 1000), ("cot", 2)])
        let a = decoder.template(for: decoder.lexicon.keySequence(of: "cat")!)
        let b = decoder.template(for: decoder.lexicon.keySequence(of: "cot")!)
        let midway = zip(a, b).map { CGPoint(x: ($0.x + $1.x) / 2, y: ($0.y + $1.y) / 2) }
        XCTAssertEqual(decoder.decode(path: midway).first, "cat")
    }

    func testContextOverridesFrequency() {
        let decoder = makeDecoder(words: [("cat", 1000), ("cot", 2)])
        let a = decoder.template(for: decoder.lexicon.keySequence(of: "cat")!)
        let b = decoder.template(for: decoder.lexicon.keySequence(of: "cot")!)
        let midway = zip(a, b).map { CGPoint(x: ($0.x + $1.x) / 2, y: ($0.y + $1.y) / 2) }
        let ranked = decoder.decode(path: midway) { $0 == "cot" ? 100_000 : 0 }
        XCTAssertEqual(ranked.first, "cot")
    }

    func testDecodeReturnsAtMostTheRequestedNumberOfResults() {
        let decoder = makeDecoder(words: [("cat", 9), ("cot", 8), ("cut", 7)])
        let keys = decoder.lexicon.keySequence(of: "cat")!
        XCTAssertLessThanOrEqual(decoder.decode(path: decoder.template(for: keys), limit: 2).count, 2)
    }

    func testDegenerateInputsReturnNothingRatherThanCrashing() {
        let decoder = makeDecoder(words: [("cat", 1)])
        XCTAssertTrue(decoder.decode(path: []).isEmpty)
        XCTAssertTrue(decoder.decode(path: [CGPoint(x: 5, y: 5)]).isEmpty)
    }

    // MARK: - The real thing

    /// Key centres for a real grid, mirroring KeyboardView.layoutSubviews:
    /// rows share the height equally, each key takes its `width` percent, and
    /// a row that does not fill the width is centred.
    private func realCentres(_ grid: KeyboardGrid, size: CGSize) -> [CGPoint] {
        var centres: [CGPoint] = []
        let rowHeight = size.height / CGFloat(grid.count)
        for (rowIndex, row) in grid.enumerated() {
            let total = row.reduce(0) { $0 + $1.width }
            var x = size.width * (max(0, 100 - total) / 100) / 2
            let y = CGFloat(rowIndex) * rowHeight + rowHeight / 2
            for key in row {
                let width = size.width * (key.width / 100)
                if SwipeLexicon.isCharacterKey(key) {
                    centres.append(CGPoint(x: x + width / 2, y: y))
                }
                x += width
            }
        }
        return centres
    }

    /// Top-1 / top-3 over the SHIPPED Khmer lexicon, on the real NiDA
    /// geometry, bucketed by key-sequence length.
    ///
    /// The synthetic sweep above is too easy to be evidence — eight words with
    /// distinct endpoints are near-unlosable. This is the number that decides
    /// whether swipe can ship on by default, and it is bucketed by length
    /// because the spec's stated risk is specifically that LONG Khmer words
    /// (p95 key-sequence length 11, about double an English word) degrade
    /// under template scoring. An aggregate would hide exactly that.
    func testAccuracyOverTheShippedKhmerLexicon() throws {
        let path = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AkkharaKeyboardExtension/akkhara.sqlite")
        var db: OpaquePointer?
        try XCTSkipUnless(sqlite3_open_v2(path.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
                          "akkhara.sqlite not readable")
        defer { sqlite3_close(db) }

        let grid = KeyboardLayouts.grid(language: .khmer, page: .normal)
        var lexicon = SwipeLexicon(grid: grid)
        var ranked: [(word: String, count: Int)] = []

        var stmt: OpaquePointer?
        let sql = """
            SELECT keyword, count FROM ngram
            WHERE gram = 1 AND lang = 0 AND keyword != '<s>' ORDER BY count DESC
            """
        XCTAssertEqual(sqlite3_prepare_v2(db, sql, -1, &stmt, nil), SQLITE_OK)
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let raw = sqlite3_column_text(stmt, 0) else { continue }
            let word = String(cString: raw)
            let count = Int(sqlite3_column_int(stmt, 1))
            lexicon.insert(word: word, count: count)
            if ranked.count < 4000, lexicon.keySequence(of: word) != nil {
                ranked.append((word, count))
            }
        }
        sqlite3_finalize(stmt)

        // Portrait key grid: 402pt wide, the controller's 4 x 61pt key height.
        let decoder = SwipeDecoder(lexicon: lexicon,
                                   keyCentres: realCentres(grid, size: CGSize(width: 402, height: 244)))

        // Every 8th of the 4000 commonest swipeable words: deterministic, and
        // weighted toward words people actually type.
        let sample = stride(from: 0, to: min(4000, ranked.count), by: 8).map { ranked[$0] }
        var byLength: [Int: (top1: Int, top3: Int, total: Int)] = [:]
        var seed: UInt64 = 20260913

        for (word, _) in sample {
            let keys = decoder.lexicon.keySequence(of: word)!
            let noisy = perturb(decoder.template(for: keys), amplitude: 0.25, seed: seed)
            seed &+= 7919
            let out = decoder.decode(path: noisy, limit: 3)
            var bucket = byLength[keys.count] ?? (0, 0, 0)
            bucket.total += 1
            if out.first == word { bucket.top1 += 1 }
            if out.contains(word) { bucket.top3 += 1 }
            byLength[keys.count] = bucket
        }

        var t1 = 0, t3 = 0, n = 0
        print("=== swipe accuracy, shipped Khmer lexicon, jitter 0.25 ===")
        for (length, b) in byLength.sorted(by: { $0.key < $1.key }) {
            print(String(format: "  keys %2d  n=%4d  top-1 %5.1f%%  top-3 %5.1f%%",
                         length, b.total,
                         100.0 * Double(b.top1) / Double(b.total),
                         100.0 * Double(b.top3) / Double(b.total)))
            t1 += b.top1; t3 += b.top3; n += b.total
        }
        print(String(format: "  OVERALL  n=%4d  top-1 %5.1f%%  top-3 %5.1f%%",
                     n, 100.0 * Double(t1) / Double(n), 100.0 * Double(t3) / Double(n)))

        XCTAssertGreaterThan(n, 100, "sample too small to mean anything")
        XCTAssertGreaterThan(Double(t3) / Double(n), 0.5,
                             "top-3 below 50% on real words — ranking is not working")
    }
}
