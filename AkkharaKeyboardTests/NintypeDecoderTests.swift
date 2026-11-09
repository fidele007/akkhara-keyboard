import XCTest

final class NintypeDecoderTests: XCTestCase {

    private static func world() throws -> SwipeBenchmark.World {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AkkharaKeyboardExtension/akkhara.sqlite")
        return try XCTUnwrap(SwipeBenchmark.loadWorld(databasePath: path.path, language: .english, stride: 60), "akkhara.sqlite not readable")
    }

    /// A small English lexicon on the real key geometry.
    private func small(_ words: [(String, Int)]) -> NintypeDecoder {
        let grid = KeyboardLayouts.grid(language: .english, page: .normal)
        var lexicon = SwipeLexicon(grid: grid)
        for (word, count) in words { lexicon.insert(word: word, count: count) }
        return NintypeDecoder(lexicon: lexicon, keyCentres: SwipeBenchmark.realCentres(grid, size: CGSize(width: 402, height: 216)))
    }

    private func idealStroke(_ word: String, _ decoder: NintypeDecoder) -> SwipeStroke {
        let keys = decoder.lexicon.keySequence(of: word)!
        var jitter = SwipeBenchmark.Jitter(state: 7)
        return SwipeBenchmark.stroke(through: keys[...], centres: decoder.keyCentres, start: 0, pitch: decoder.keyPitch, noise: 0.1, jitter: &jitter)
    }

    func testSingleStrokeDecodesItsWord() {
        let decoder = small([("cat", 10), ("car", 10), ("cot", 10), ("hello", 10), ("world", 10)])
        for word in ["cat", "hello", "world"] {
            XCTAssertEqual(decoder.scored(touches: [idealStroke(word, decoder)], limit: 3).first?.word, word, word)
        }
    }

    func testPrefixIsKeptAsTyped() {
        let decoder = small([("unbelievable", 10), ("unlikely", 10)])
        let keys = decoder.lexicon.keySequence(of: "unbelievable")!
        var jitter = SwipeBenchmark.Jitter(state: 3)
        let stroke = SwipeBenchmark.stroke(through: keys.dropFirst(2), centres: decoder.keyCentres, start: 0, pitch: decoder.keyPitch, noise: 0.1, jitter: &jitter)
        XCTAssertEqual(decoder.scored(touches: [stroke], prefix: "Un").first?.word, "Unbelievable")
    }

    func testLoneTapReturnsNothing() {
        let decoder = small([("a", 10), ("cat", 10)])
        let tap = SwipeStroke(points: [decoder.keyCentres[0]], times: [0])
        XCTAssertTrue(decoder.scored(touches: [tap]).isEmpty)
        XCTAssertTrue(decoder.scored(touches: []).isEmpty)
    }

    func testUnmatchedPathReturnsNothing() {
        // q to p along the top row spells no word of this lexicon.
        let decoder = small([("cat", 10), ("dog", 10)])
        let line = SwipeStroke(points: (0 ... 10).map { CGPoint(x: 20 + CGFloat($0) * 36, y: 20) }, times: (0 ... 10).map { Double($0) * 0.02 })
        XCTAssertTrue(decoder.scored(touches: [line]).isEmpty)
    }

    func testSearchStaysUnderTheTimeBudget() throws {
        let world = try Self.world()
        let decoder = NintypeDecoder(lexicon: world.decoder.lexicon, keyCentres: world.decoder.keyCentres)
        let long = SwipeBenchmark.simulate(.human, keys: world.decoder.lexicon.keySequence(of: "internationalization")!, decoder: world.decoder, seed: 5)
        let began = Date()
        _ = decoder.scored(touches: long, limit: 6)
        XCTAssertLessThan(Date().timeIntervalSince(began), 0.25)
    }

    func testSingleFingerHumanSwipesTop1() throws {
        let world = try Self.world()
        let decoder = NintypeDecoder(lexicon: world.decoder.lexicon, keyCentres: world.decoder.keyCentres)
        var right = 0, total = 0
        for (index, keys) in world.sample.enumerated() where keys.count >= 3 && total < 60 {
            let strokes = SwipeBenchmark.simulate(.human, keys: keys, decoder: world.decoder, seed: UInt64(100 + index))
            total += 1
            if decoder.scored(touches: strokes, limit: 3).first?.word == world.words[index] { right += 1 }
        }
        print("NINTYPE single-finger human top-1 \(right)/\(total)")
        XCTAssertGreaterThanOrEqual(Double(right) / Double(total), 0.6)
    }

    // MARK: - Several fingers

    private func englishWorld() throws -> (SwipeBenchmark.World, NintypeDecoder) {
        let world = try Self.world()
        return (world, NintypeDecoder(lexicon: world.decoder.lexicon, keyCentres: world.decoder.keyCentres))
    }

    func testImportantFromTwoSwipesAndTwoTaps() throws {
        let (world, decoder) = try englishWorld()
        let keys = world.decoder.lexicon.keySequence(of: "important")!
        for seed in 1 ... 5 {
            let touches = SwipeBenchmark.simulate(.swipeSwipeTapTap, keys: keys, decoder: world.decoder, seed: UInt64(seed))
            XCTAssertEqual(decoder.scored(touches: touches, limit: 3).first?.word, "important", "seed \(seed)")
        }
    }

    func testTapsAreSoftPoints() throws {
        let (world, decoder) = try englishWorld()
        let keys = world.decoder.lexicon.keySequence(of: "important")!
        var touches = SwipeBenchmark.simulate(.swipeSwipeTapTap, keys: keys, decoder: world.decoder, seed: 2)
        // The tap for n lands on a neighbour (b or m); the word should still decode.
        let n = keys[keys.count - 2]
        let neighbour = world.decoder.nearestKeys(to: world.decoder.keyCentres[n], count: 2).first { $0 != n }!
        touches[2] = SwipeStroke(points: [world.decoder.keyCentres[neighbour]], times: touches[2].times)
        XCTAssertEqual(decoder.scored(touches: touches, limit: 3).first?.word, "important")
    }

    func testOverlappingFingersKeepBothTails() throws {
        let (world, decoder) = try englishWorld()
        var right = 0, total = 0
        for (index, keys) in world.sample.enumerated() where keys.count >= 5 && total < 30 {
            let touches = SwipeBenchmark.simulate(.twoOverlap150, keys: keys, decoder: world.decoder, seed: UInt64(300 + index))
            total += 1
            if decoder.scored(touches: touches, limit: 3).first?.word == world.words[index] { right += 1 }
        }
        print("NINTYPE two fingers 150 ms overlap top-1 \(right)/\(total)")
        // A floor, not a target: the Current engine scores about 94% here (see the benchmark report).
        XCTAssertGreaterThanOrEqual(Double(right) / Double(total), 0.5)
    }

    func testThreeTouchesDoNotCrash() throws {
        let (world, decoder) = try englishWorld()
        let keys = world.decoder.lexicon.keySequence(of: "important")!
        let touches = SwipeBenchmark.simulate(.threeOverlap150, keys: keys, decoder: world.decoder, seed: 1)
        XCTAssertEqual(touches.count, 3)
        _ = decoder.scored(touches: touches, limit: 3)
        _ = decoder.scored(touches: touches + touches, limit: 3)
    }
}
