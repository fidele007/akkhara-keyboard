import XCTest

/// The Nintype port (research/nintype-port-spec.md). Strokes come from SwipeBenchmark.kinematicStroke:
/// the finger lands, slows at corners and pauses on doubled letters, which is what Nintype's touch model
/// reads (constant-speed lines with no touch-down dwell lose their first point, as in Nintype).
final class NintypeDecoderTests: XCTestCase {

    private static let shared: SwipeBenchmark.World? = {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AkkharaKeyboardExtension/akkhara.sqlite")
        return SwipeBenchmark.loadWorld(databasePath: path.path, language: .english, stride: 60)
    }()

    private func englishWorld() throws -> (SwipeBenchmark.World, NintypeDecoder) {
        let world = try XCTUnwrap(Self.shared, "akkhara.sqlite not readable")
        return (world, NintypeDecoder(lexicon: world.decoder.lexicon, keyCentres: world.decoder.keyCentres))
    }

    /// A small English lexicon on the real key geometry.
    private func small(_ words: [(String, Int)]) -> NintypeDecoder {
        let grid = KeyboardLayouts.grid(language: .english, page: .normal)
        var lexicon = SwipeLexicon(grid: grid)
        for (word, count) in words { lexicon.insert(word: word, count: count) }
        return NintypeDecoder(lexicon: lexicon, keyCentres: SwipeBenchmark.realCentres(grid, size: CGSize(width: 402, height: 216)))
    }

    private func swipe(_ word: String, _ decoder: NintypeDecoder, seed: UInt64 = 7) -> SwipeStroke {
        let keys = decoder.lexicon.keySequence(of: word)!
        var jitter = SwipeBenchmark.Jitter(state: seed)
        return SwipeBenchmark.kinematicStroke(keys[...], centres: decoder.keyCentres, pitch: SwipeDecoder.pitch(of: decoder.keyCentres), start: 0, jitter: &jitter)
    }

    private func top(_ decoder: NintypeDecoder, _ touches: [SwipeStroke], prefix: String = "") -> String? {
        decoder.scored(touches: touches, prefix: prefix, limit: 3).first?.word
    }

    func testSingleStrokeDecodesItsWord() {
        let decoder = small([("cat", 10), ("car", 10), ("cot", 10), ("hello", 10), ("world", 10)])
        for word in ["cat", "hello", "world"] { XCTAssertEqual(top(decoder, [swipe(word, decoder)]), word, word) }
    }

    func testPrefixIsKeptAsTyped() {
        let decoder = small([("unbelievable", 10), ("unlikely", 10)])
        let keys = decoder.lexicon.keySequence(of: "unbelievable")!
        var jitter = SwipeBenchmark.Jitter(state: 3)
        let stroke = SwipeBenchmark.kinematicStroke(keys.dropFirst(2), centres: decoder.keyCentres, pitch: SwipeDecoder.pitch(of: decoder.keyCentres), start: 0, jitter: &jitter)
        XCTAssertEqual(top(decoder, [stroke], prefix: "Un"), "Unbelievable")
    }

    func testLoneTapReturnsNothing() {
        let decoder = small([("a", 10), ("cat", 10)])
        XCTAssertTrue(decoder.scored(touches: [SwipeStroke(points: [decoder.keyCentres[0]], times: [0])]).isEmpty)
        XCTAssertTrue(decoder.scored(touches: []).isEmpty)
    }

    // MARK: - regressions found while porting (each was a deviation from the decompiled engine)

    /// The per-search re-expansion cap counts each letter string; keyed on the (empty) word it stopped
    /// every search after three steps ("amount" came out as "am").
    func testLongWordIsNotCutShort() throws {
        let (world, decoder) = try englishWorld()
        for word in ["amount", "published", "evening"] {
            let keys = try XCTUnwrap(world.decoder.lexicon.keySequence(of: word))
            let strokes = SwipeBenchmark.simulate(.kinematic, keys: keys, decoder: world.decoder, seed: 11)
            XCTAssertEqual(top(decoder, strokes), word, word)
        }
    }

    /// seekPreordainedNextSteps never skips a target on the finger's own point: that is how a doubled letter
    /// re-uses the point it paused on.
    func testDoubledLetters() throws {
        let (world, decoder) = try englishWorld()
        for word in ["jimmy", "suffer", "speech"] {
            let keys = try XCTUnwrap(world.decoder.lexicon.keySequence(of: word))
            let strokes = SwipeBenchmark.simulate(.kinematic, keys: keys, decoder: world.decoder, seed: 5)
            XCTAssertEqual(top(decoder, strokes), word, word)
        }
    }

    /// canAdvanceEx offers skip branches (a letter the finger cut past) alongside the plain advance. The
    /// synthetic "status" stroke is as close to "stays" with Nintype's two-stage smoothing, so it must only
    /// be offered.
    func testCutCornerLetterIsSkipped() throws {
        let (world, decoder) = try englishWorld()
        for word in ["impossible", "importance", "status"] {
            let keys = try XCTUnwrap(world.decoder.lexicon.keySequence(of: word))
            let strokes = SwipeBenchmark.simulate(.kinematic, keys: keys, decoder: world.decoder, seed: 3)
            let words = decoder.scored(touches: strokes, limit: 3).map(\.word)
            if word == "status" { XCTAssertTrue(words.contains(word), "\(word): \(words)") } else { XCTAssertEqual(words.first, word, word) }
        }
    }

    /// The first letter may come from another touch's first point within 0.15 s of the first focus.
    func testOtherThumbStartsTheWord() throws {
        let (world, decoder) = try englishWorld()
        let keys = try XCTUnwrap(world.decoder.lexicon.keySequence(of: "the"))
        let strokes = SwipeBenchmark.simulate(.kinematicTwo, keys: keys, decoder: world.decoder, seed: 20261106 &+ 7919)
        XCTAssertEqual(top(decoder, strokes), "the")
    }

    /// MooMergeBuffer::update 2b: a pause between touches that stands out splits them into two words.
    func testTimingGapSplitsIntoTwoWords() throws {
        let (world, decoder) = try englishWorld()
        let centres = world.decoder.keyCentres, pitch = SwipeDecoder.pitch(of: centres)
        func strokes(_ w1: String, _ w2: String, gap: Double) -> [SwipeStroke] {
            var j = SwipeBenchmark.Jitter(state: 9)
            let a = SwipeBenchmark.kinematicStroke(world.decoder.lexicon.keySequence(of: w1)![...], centres: centres, pitch: pitch, start: 0, jitter: &j)
            let b = SwipeBenchmark.kinematicStroke(world.decoder.lexicon.keySequence(of: w2)![...], centres: centres, pitch: pitch, start: a.times.last! + gap, jitter: &j)
            return [a, b]
        }
        XCTAssertEqual(top(decoder, strokes("hello", "world", gap: 0.6)), "hello world")
        // The split is what is tested: the synthetic "thank" (a slowdown at every corner) reads as "thad"
        // with Nintype's slow-turn rule, but the gap still starts a second word.
        let thank = decoder.scored(touches: strokes("thank", "you", gap: 0.45), limit: 3).map(\.word)
        XCTAssertTrue(thank.first?.hasSuffix(" you") == true, "\(thank)")
        XCTAssertFalse(decoder.scored(touches: strokes("hello", "world", gap: 0.15)).contains { $0.word.contains(" ") },
                       "a short gap stays one word")
    }

    /// AutospaceModule::onDetectEarlySplit: a split that wins lowers the learned factor, so the next gap splits sooner.
    func testWinningSplitLowersTheLearnedFactor() throws {
        var (world, decoder) = try englishWorld()
        let learned = NinAutospace(clock: { 0 })
        decoder.autospace = learned
        let centres = world.decoder.keyCentres, pitch = SwipeDecoder.pitch(of: centres)
        var j = SwipeBenchmark.Jitter(state: 9)
        let a = SwipeBenchmark.kinematicStroke(world.decoder.lexicon.keySequence(of: "hello")![...], centres: centres, pitch: pitch, start: 0, jitter: &j)
        let b = SwipeBenchmark.kinematicStroke(world.decoder.lexicon.keySequence(of: "world")![...], centres: centres, pitch: pitch, start: a.times.last! + 0.25, jitter: &j)
        XCTAssertEqual(top(decoder, [a, b]), "hello world")
        XCTAssertLessThan(learned.factor(), 1)
    }

    // MARK: - accuracy floors (the full comparison is in SwipeBenchmark)

    func testSingleFingerTop1() throws {
        let (world, decoder) = try englishWorld()
        var right = 0, total = 0
        for (index, keys) in world.sample.enumerated() where keys.count >= 3 && total < 60 {
            let strokes = SwipeBenchmark.simulate(.kinematic, keys: keys, decoder: world.decoder, seed: UInt64(100 + index))
            total += 1
            if top(decoder, strokes) == world.words[index] { right += 1 }
        }
        print("NINTYPE single-finger top-1 \(right)/\(total)")
        XCTAssertGreaterThanOrEqual(Double(right) / Double(total), 0.8)
    }

    func testTwoThumbsTop1() throws {
        let (world, decoder) = try englishWorld()
        var right = 0, total = 0
        for (index, keys) in world.sample.enumerated() where keys.count >= 3 && total < 60 {
            let strokes = SwipeBenchmark.simulate(.kinematicTwo, keys: keys, decoder: world.decoder, seed: UInt64(300 + index))
            total += 1
            if top(decoder, strokes) == world.words[index] { right += 1 }
        }
        print("NINTYPE two-thumb top-1 \(right)/\(total)")
        XCTAssertGreaterThanOrEqual(Double(right) / Double(total), 0.8)
    }

    func testSearchStaysUnderTheTimeBudget() throws {
        let (world, decoder) = try englishWorld()
        let keys = try XCTUnwrap(world.decoder.lexicon.keySequence(of: "internationalization"))
        let long = SwipeBenchmark.simulate(.kinematic, keys: keys, decoder: world.decoder, seed: 5)
        let began = Date()
        _ = decoder.scored(touches: long, limit: 6)
        XCTAssertLessThan(Date().timeIntervalSince(began), 0.25)
    }

    func testThreeTouchesDoNotCrash() throws {
        let (world, decoder) = try englishWorld()
        let keys = try XCTUnwrap(world.decoder.lexicon.keySequence(of: "important"))
        let touches = SwipeBenchmark.simulate(.threeOverlap150, keys: keys, decoder: world.decoder, seed: 1)
        XCTAssertEqual(touches.count, 3)
        _ = decoder.scored(touches: touches, limit: 3)
        _ = decoder.scored(touches: touches + touches, limit: 3)
    }

    /// MooTouchPoint::getImportanceScore floors a touch's first point at 7, so a stroke that leaves its first key
    /// after a 30 ms touch still starts there (from a real "hello" whose h was dropped).
    func testBriefTouchDownKeepsTheFirstKey() {
        let centres = small([("cat", 10)]).keyCentres
        let h = centres[15], o = centres[8]                                     // qwertyuiop asdfgHjkl
        var pts = [h], times = [0.0]
        for k in 1 ... 40 {
            let f = CGFloat(k) / 40
            pts.append(CGPoint(x: h.x + (o.x - h.x) * f, y: h.y + (o.y - h.y) * f)); times.append(0.03 + 0.004 * Double(k))
        }
        let touch = NintypeDecoder.replay([SwipeStroke(points: pts, times: times)],
                                          board: NinBoard(keyCentres: centres, density: NintypeDecoder.pointDensity,
                                                          uiScale: NintypeDecoder.pointUIScale)).first
        XCTAssertEqual(touch?.points.first?.key, 15)
    }

    /// Mootouch::isSimpleTap, which "Nintype touches" uses to tell a tap from a stroke at lift-off.
    func testSimpleTapRule() {
        let decoder = small([("cat", 10)])
        let centres = decoder.keyCentres, g = decoder.keyCentres[6]           // "g"
        func touch(_ moves: [(CGFloat, CGFloat)], over duration: Double) -> SwipeStroke {
            let pts = [g] + moves.map { CGPoint(x: g.x + $0.0, y: g.y + $0.1) }
            return SwipeStroke(points: pts, times: pts.indices.map { duration * Double($0) / Double(pts.count - 1) })
        }
        XCTAssertTrue(NintypeDecoder.isSimpleTap(touch([(0, 0)], over: 0.08), keyCentres: centres, density: NintypeDecoder.pointDensity, uiScale: NintypeDecoder.pointUIScale), "still")
        XCTAssertTrue(NintypeDecoder.isSimpleTap(touch([(2, 1)], over: 0.05), keyCentres: centres, density: NintypeDecoder.pointDensity, uiScale: NintypeDecoder.pointUIScale), "quick wobble")
        var jitter = SwipeBenchmark.Jitter(state: 4)
        let gh = SwipeBenchmark.kinematicStroke([6, 7][...], centres: centres, pitch: SwipeDecoder.pitch(of: centres), start: 0, jitter: &jitter)
        XCTAssertFalse(NintypeDecoder.isSimpleTap(gh, keyCentres: centres, density: NintypeDecoder.pointDensity, uiScale: NintypeDecoder.pointUIScale),
                       "a finger stroke from g to h")
        XCTAssertTrue(NintypeDecoder.isSimpleTap(touch([(1, 0), (2, 0), (3, 1)], over: 0.3), keyCentres: centres, density: NintypeDecoder.pointDensity, uiScale: NintypeDecoder.pointUIScale),
                      "a long press that drifted 3 pt (under 4 pt) is still a tap")
        XCTAssertFalse(NintypeDecoder.isSimpleTap(touch([(2, 0), (4, 0), (6, 1)], over: 0.3), keyCentres: centres, density: NintypeDecoder.pointDensity, uiScale: NintypeDecoder.pointUIScale),
                       "a long press that drifted 6 pt is a stroke in Nintype")
    }
}
