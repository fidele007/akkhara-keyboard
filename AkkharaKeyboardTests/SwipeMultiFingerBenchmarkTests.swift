import XCTest

/// Guards the multi-finger decoder against the benchmark's legacy baseline:
/// single-finger accuracy must not move, and the cases the old merge breaks
/// (overlapping fingers, mistapped second finger) must stay fixed.
final class SwipeMultiFingerBenchmarkTests: XCTestCase {

    func testStrokeDecodingBeatsTheLegacyMergeWithoutHurtingSingleFingerSwipes() throws {
        let path = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AkkharaKeyboardExtension/akkhara.sqlite")
        let world = try XCTUnwrap(SwipeBenchmark.loadWorld(databasePath: path.path, stride: 60),
                                  "akkhara.sqlite not readable")
        let scenarios: [SwipeBenchmark.Scenario] = [.single, .twoOverlap150, .threeOverlap150, .tapMistap]
        let table = SwipeBenchmark.run(world: world, scenarios: scenarios)
        func top1(_ scenario: Int, _ config: Int) -> Double {
            Double(table[scenario][config].top1) / Double(table[scenario][config].total)
        }
        let legacy = 0, winner = 2
        XCTAssertGreaterThanOrEqual(top1(0, winner), top1(0, legacy) - 0.01, "single-finger swipes regressed")
        XCTAssertGreaterThan(top1(1, winner), top1(1, legacy) + 0.3, "overlapping fingers not fixed")
        XCTAssertGreaterThan(top1(2, winner), top1(2, legacy) + 0.3, "three strokes not fixed")
        XCTAssertGreaterThan(top1(3, winner), top1(3, legacy) + 0.05, "soft taps did not beat forced taps")
    }

    /// English is mostly swiped after typing the first letters; the typed letters must reach the stroke decoder too.
    func testTypedLettersFollowedByATwoFingerSwipeDecodeFromStrokes() throws {
        let path = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AkkharaKeyboardExtension/akkhara.sqlite")
        let world = try XCTUnwrap(SwipeBenchmark.loadWorld(databasePath: path.path, language: .english, stride: 60),
                                  "akkhara.sqlite not readable")
        let table = SwipeBenchmark.run(world: world, scenarios: [.prefixOverlap150])
        let legacy = Double(table[0][0].top1) / Double(table[0][0].total)
        let winner = Double(table[0][2].top1) / Double(table[0][2].total)
        XCTAssertGreaterThan(winner, legacy + 0.3, "typed letters + two fingers not fixed")
    }

    /// "lookin" with one finger and a tap on g with the other.
    func testLastLetterTappedByTheSecondFingerDecodes() throws {
        let path = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AkkharaKeyboardExtension/akkhara.sqlite")
        let world = try XCTUnwrap(SwipeBenchmark.loadWorld(databasePath: path.path, language: .english, stride: 60),
                                  "akkhara.sqlite not readable")
        let table = SwipeBenchmark.run(world: world, scenarios: [.closingTap])
        let legacy = Double(table[0][0].top1) / Double(table[0][0].total)
        let winner = Double(table[0][2].top1) / Double(table[0][2].total)
        print("closing tap top-1: legacy \(legacy), strokes \(winner)")
        XCTAssertGreaterThan(winner, legacy + 0.05, "closing tap not fixed")
    }

    /// Corner-cutting, offset, overshooting swipes: forgiving misses along the heading must keep its gain.
    func testForgivingMissesAlongTheHeadingHelpsHumanLikeSwipes() throws {
        let path = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AkkharaKeyboardExtension/akkhara.sqlite")
        let world = try XCTUnwrap(SwipeBenchmark.loadWorld(databasePath: path.path, stride: 60),
                                  "akkhara.sqlite not readable")
        var strict = SwipeDecoder.Weights.default; strict.along = 1
        let decoder = SwipeDecoder(lexicon: world.decoder.lexicon, keyCentres: world.decoder.keyCentres, weights: strict)
        let before = SwipeBenchmark.World(language: world.language, decoder: decoder, sample: world.sample, words: world.words)
        let config = [SwipeBenchmark.configs[2]]
        let old = SwipeBenchmark.run(world: before, scenarios: [.human], configs: config)[0][0]
        let new = SwipeBenchmark.run(world: world, scenarios: [.human], configs: config)[0][0]
        XCTAssertGreaterThan(Double(new.top1) / Double(new.total), Double(old.top1) / Double(old.total) + 0.1)
    }

    /// Right thumb swipes, left swipes, right taps, left taps: "important" is impo, rta, n, t.
    func testTwoSwipesThenTwoTapsDecode() throws {
        let path = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AkkharaKeyboardExtension/akkhara.sqlite")
        let world = try XCTUnwrap(SwipeBenchmark.loadWorld(databasePath: path.path, language: .english, stride: 60),
                                  "akkhara.sqlite not readable")
        let row = SwipeBenchmark.run(world: world, scenarios: [.swipeSwipeTapTap], configs: [SwipeBenchmark.configs[2]])[0][0]
        XCTAssertGreaterThan(Double(row.top1) / Double(row.total), 0.8)
    }

    /// Old against new: the Current decoder's best strategy and the Nintype-style decoder on the same
    /// seeded gestures. Prints the table (prefix ENGINES); asserts only a regression floor on the gesture this engine was built for.
    func testBenchmarkReportsBothEngines() throws {
        let path = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AkkharaKeyboardExtension/akkhara.sqlite")
        let log: (String) -> Void = { print("ENGINES " + $0) }
        let english = try XCTUnwrap(SwipeBenchmark.loadWorld(databasePath: path.path, language: .english, stride: 60), "akkhara.sqlite not readable")
        let scenarios: [SwipeBenchmark.Scenario] = [.single, .human, .twoOverlap150, .twoOverlap300, .threeOverlap150,
                                                    .tapExact, .tapMistap, .closingTap, .prefixOverlap150, .swipeSwipeTapTap,
                                                    .kinematic, .kinematicTwo, .kinematicSwipeSwipeTapTap]
        log("=== English")
        let table = SwipeBenchmark.run(world: english, scenarios: scenarios, configs: SwipeBenchmark.engineConfigs, log: log)
        let khmer = try XCTUnwrap(SwipeBenchmark.loadWorld(databasePath: path.path, language: .khmer, stride: 60), "akkhara.sqlite not readable")
        log("=== Khmer")
        _ = SwipeBenchmark.run(world: khmer, scenarios: [.single, .human, .twoOverlap150, .closingTap], configs: SwipeBenchmark.engineConfigs, log: log)
        // Floors, not wins. The Nintype port reads touches the way Nintype does (a landing dwell, slowing at
        // corners), so it is held to the real-hand scenarios; the constant-speed ones are for the Current engine.
        for (scenario, floor) in [(SwipeBenchmark.Scenario.kinematic, 0.8), (.kinematicTwo, 0.8), (.kinematicSwipeSwipeTapTap, 0.4)] {
            let row = table[scenarios.firstIndex(of: scenario)!][1]
            XCTAssertGreaterThanOrEqual(Double(row.top1) / Double(row.total), floor, "Nintype-style regressed on \(scenario.name)")
        }
    }
}
