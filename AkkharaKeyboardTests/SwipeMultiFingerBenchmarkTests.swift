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
}
