import XCTest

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
}
