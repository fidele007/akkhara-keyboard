import XCTest

final class SwipePathTests: XCTestCase {

    private let accuracy: CGFloat = 0.0001

    // MARK: - resample

    func testResampleReturnsExactlyTheRequestedPointCount() {
        let line = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)]
        XCTAssertEqual(SwipePath.resample(line, to: 32).count, 32)
        XCTAssertEqual(SwipePath.resample(line, to: 2).count, 2)
    }

    func testResamplePreservesEndpoints() {
        let path = [CGPoint(x: 3, y: 7), CGPoint(x: 40, y: 2), CGPoint(x: 90, y: 55)]
        let out = SwipePath.resample(path, to: 16)
        XCTAssertEqual(out.first!.x, 3, accuracy: accuracy)
        XCTAssertEqual(out.first!.y, 7, accuracy: accuracy)
        XCTAssertEqual(out.last!.x, 90, accuracy: accuracy)
        XCTAssertEqual(out.last!.y, 55, accuracy: accuracy)
    }

    func testResampleSpacesPointsUniformlyAlongAStraightLine() {
        let out = SwipePath.resample([CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)], to: 11)
        for (index, point) in out.enumerated() {
            XCTAssertEqual(point.x, CGFloat(index) * 10, accuracy: 0.001, "point \(index)")
            XCTAssertEqual(point.y, 0, accuracy: 0.001)
        }
    }

    func testResampleOfAnLShapedPathPutsTheMidSampleAtTheCorner() {
        // Two equal 50-unit legs; the 3rd of 5 samples lands exactly on the bend.
        let out = SwipePath.resample([CGPoint(x: 0, y: 0), CGPoint(x: 50, y: 0), CGPoint(x: 50, y: 50)], to: 5)
        XCTAssertEqual(out[2].x, 50, accuracy: 0.001)
        XCTAssertEqual(out[2].y, 0, accuracy: 0.001)
    }

    func testResampleHandlesDegenerateInput() {
        XCTAssertTrue(SwipePath.resample([], to: 8).isEmpty)
        let single = SwipePath.resample([CGPoint(x: 5, y: 5)], to: 8)
        XCTAssertEqual(single.count, 8)
        XCTAssertTrue(single.allSatisfy { $0 == CGPoint(x: 5, y: 5) })
        // A zero-length path (all points identical) must not divide by zero.
        let stationary = SwipePath.resample(Array(repeating: CGPoint(x: 2, y: 2), count: 4), to: 8)
        XCTAssertEqual(stationary.count, 8)
    }

    // MARK: - distances

    func testLocationDistanceIsZeroForIdenticalPathsAndPositiveOtherwise() {
        let a = SwipePath.resample([CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)], to: 32)
        let b = SwipePath.resample([CGPoint(x: 0, y: 20), CGPoint(x: 100, y: 20)], to: 32)
        XCTAssertEqual(SwipePath.locationDistance(a, a), 0, accuracy: accuracy)
        XCTAssertEqual(SwipePath.locationDistance(a, b), 20, accuracy: 0.001)
    }

    func testShapeDistanceIgnoresTranslationAndScale() {
        let small = SwipePath.resample([CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0), CGPoint(x: 10, y: 10)], to: 32)
        let large = SwipePath.resample([CGPoint(x: 500, y: 300), CGPoint(x: 600, y: 300), CGPoint(x: 600, y: 400)], to: 32)
        XCTAssertEqual(SwipePath.shapeDistance(small, large), 0, accuracy: 0.001)
        // …but location distance must still see them as far apart.
        XCTAssertGreaterThan(SwipePath.locationDistance(small, large), 100)
    }

    func testDistanceBetweenMismatchedLengthsIsRejectedNotCrashing() {
        let a = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 1)]
        let b = [CGPoint(x: 0, y: 0)]
        XCTAssertEqual(SwipePath.locationDistance(a, b), .greatestFiniteMagnitude)
    }

    func testDwellsFindAFingerThatStayedPut() {
        // Moving, then 0.4 s within 3 points, then moving again.
        let points = [CGPoint(x: 0, y: 0), CGPoint(x: 40, y: 0), CGPoint(x: 41, y: 1), CGPoint(x: 80, y: 0)]
        let times = [0.0, 0.1, 0.5, 0.6]
        XCTAssertEqual(SwipePath.dwells(points, times: times, radius: 10), [SwipeDwell(point: CGPoint(x: 40, y: 0), strength: 1)])
    }

    func testDwellsIgnoreAFastSwipeAndMismatchedInput() {
        let points = [CGPoint(x: 0, y: 0), CGPoint(x: 40, y: 0), CGPoint(x: 80, y: 0)]
        XCTAssertEqual(SwipePath.dwells(points, times: [0, 0.05, 0.1], radius: 10), [])
        XCTAssertEqual(SwipePath.dwells(points, times: [0, 1], radius: 10), [])
    }

    func testDwellsCountAPauseBeforeLiftingToo() {
        let points = [CGPoint(x: 0, y: 0), CGPoint(x: 40, y: 0), CGPoint(x: 40, y: 0)]
        XCTAssertEqual(SwipePath.dwells(points, times: [0, 0.1, 0.6], radius: 10), [SwipeDwell(point: CGPoint(x: 40, y: 0), strength: 1)])
    }

    func testDwellStrengthGrowsWithThePause() {
        let points = [CGPoint(x: 0, y: 0), CGPoint(x: 40, y: 0), CGPoint(x: 40, y: 0), CGPoint(x: 80, y: 0)]
        // A corner-length linger is ignored; 0.2 s is half sure; 0.28 s and up is sure.
        XCTAssertEqual(SwipePath.dwells(points, times: [0, 0.1, 0.2, 0.3], radius: 10), [])
        let half = SwipePath.dwells(points, times: [0, 0.1, 0.3, 0.4], radius: 10)
        XCTAssertEqual(half.count, 1)
        XCTAssertEqual(half[0].strength, 0.5, accuracy: 0.01)
        XCTAssertEqual(SwipePath.dwells(points, times: [0, 0.1, 0.5, 0.6], radius: 10).first?.strength, 1)
    }

    func testASwipeThroughTheSpaceBarSplitsIntoWords() {
        let space = CGRect(x: 100, y: 200, width: 200, height: 50)
        let a = [CGPoint(x: 0, y: 0), CGPoint(x: 120, y: 100)]
        let dip = [CGPoint(x: 150, y: 230), CGPoint(x: 160, y: 240)]
        let b = [CGPoint(x: 200, y: 100), CGPoint(x: 300, y: 0)]
        let points = a + dip + b
        let split = SwipePath.splitAtSpace(points, times: points.indices.map(Double.init), space: space, minLength: 20)
        XCTAssertTrue(split.crossed)
        XCTAssertFalse(split.endsOnSpace)
        XCTAssertEqual(split.pieces.map(\.points), [a, b])
        XCTAssertEqual(split.pieces[1].times, [4, 5])
    }

    func testGrazingTheSpaceBarIsNoSplitAndEndingOnItIsAWordAndASpace() {
        let space = CGRect(x: 100, y: 200, width: 200, height: 50)
        let graze = [CGPoint(x: 0, y: 0), CGPoint(x: 150, y: 205), CGPoint(x: 300, y: 0)]
        XCTAssertFalse(SwipePath.splitAtSpace(graze, times: [0, 1, 2], space: space, minLength: 20).crossed)
        let ending = [CGPoint(x: 0, y: 0), CGPoint(x: 120, y: 100), CGPoint(x: 150, y: 240), CGPoint(x: 152, y: 190)]
        let split = SwipePath.splitAtSpace(ending, times: [0, 1, 2, 3], space: space, minLength: 20)
        XCTAssertEqual(split.pieces.count, 1)      // the stub after the bar is too short to be a word
        XCTAssertTrue(split.endsOnSpace)
        let onBar = SwipePath.splitAtSpace(Array(ending.prefix(3)), times: [0, 1, 2], space: space, minLength: 20)
        XCTAssertTrue(onBar.endsOnSpace)
    }

    /// AutospaceModule::calculateTimingReductionBetweenTouches / automergeAllowanceCheck.
    func testAPressNearTheLiftGetsMoreTimeToContinueTheWord() {
        // At the lift spot: (0.05 + 0.05 one touch near) * T * 4 = 0.1 s with T = 0.25.
        XCTAssertEqual(SwipePath.mergeReduction(distance: 0, typicalGap: 0.25), 0.1, accuracy: 1e-6)
        XCTAssertEqual(SwipePath.mergeReduction(distance: 0.7, typicalGap: 0.25), 0.023, accuracy: 1e-6)
        XCTAssertEqual(SwipePath.mergeReduction(distance: 2, typicalGap: 0.25), 0)
        // Window 0.5 s: 0.55 s continues at the lift spot, not two keys away.
        XCTAssertTrue(SwipePath.continuesWord(pause: 0.55, distance: 0.1, typicalGap: 0.25))
        XCTAssertFalse(SwipePath.continuesWord(pause: 0.55, distance: 2, typicalGap: 0.25))
        XCTAssertTrue(SwipePath.continuesWord(pause: 0.45, distance: 2, typicalGap: 0.25))
    }

    /// AutospaceModule::onDetectEarlySplit + the ChasingFloat in updateAutospaceTimedMerge.
    func testTheLearnedAutospaceFactorDropsOnAnEarlySplitAndRecovers() {
        var now: TimeInterval = 100
        let learned = NinAutospace(clock: { now })
        XCTAssertEqual(learned.factor(), 1)
        learned.earlySplit(gap: 0.3, delay: 0.5)                  // 0.85 * 0.3 / 0.5
        XCTAssertEqual(learned.factor(), 0.51, accuracy: 1e-6)
        learned.earlySplit(gap: 0.5, delay: 0.5)                  // min: a later, longer split does not raise it
        XCTAssertEqual(learned.factor(), 0.51, accuracy: 1e-6)
        now += 0.5                                                // 30 frames at the 0.004 cap
        XCTAssertEqual(learned.factor(), 0.63, accuracy: 1e-3)
        now += 10
        XCTAssertEqual(learned.factor(), 1, accuracy: 0.01)
    }

    func testTheMergeWindowFollowsTheUsersPauseWithinLimits() {
        XCTAssertEqual(SwipePath.mergeWindow(typicalGap: SwipePath.startingGap), 0.5, accuracy: 1e-9)
        XCTAssertEqual(SwipePath.mergeWindow(typicalGap: 0.05), 0.3, accuracy: 1e-9)
        XCTAssertEqual(SwipePath.mergeWindow(typicalGap: 0.6), 0.67)
        XCTAssertEqual(SwipePath.mergeWindow(typicalGap: 2), 2, "never under f T")
        XCTAssertEqual(SwipePath.mergeWindow(typicalGap: 0.4, learned: 0.5), 0.45, accuracy: 1e-9)
        var typical = SwipePath.startingGap
        for _ in 0 ..< 50 { typical = SwipePath.typicalGap(typical, after: 0.4) }
        XCTAssertEqual(typical, 0.4, accuracy: 0.01)
    }
}
