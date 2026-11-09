import XCTest

final class NTTimelineTests: XCTestCase {
    private let pitch: CGFloat = 40

    private func touch(_ id: Int, _ points: [(CGFloat, CGFloat, Double)]) -> NTTouch {
        NTTouch(stroke: SwipeStroke(points: points.map { CGPoint(x: $0.0, y: $0.1) }, times: points.map { $0.2 }), id: id)
    }

    private func hands(_ timeline: NTTimeline) -> [Int: NTHand] {
        Dictionary(timeline.points.map { ($0.touch, $0.hand) }, uniquingKeysWith: { first, _ in first })
    }

    func testEarliestTouchOnTheLeftHalfIsLeftAndItsOverlapPartnerRight() {
        let left = touch(0, [(50, 0, 0), (60, 0, 0.3)])
        let right = touch(1, [(300, 0, 0.1), (310, 0, 0.4)])
        let later = touch(2, [(300, 0, 2.0)])
        let h = hands(NTTimeline(touches: [right, later, left], boardWidth: 400, keyPitch: pitch))
        XCTAssertEqual(h[0], .left)
        XCTAssertEqual(h[1], .right)
        XCTAssertEqual(h[2], .right, "a touch overlapping nothing takes its side from where it is")
    }

    func testSameFingerTimeWeights() {
        XCTAssertEqual(NTTimeline.sameTimeWeight(0.05), 1.0)
        XCTAssertEqual(NTTimeline.sameTimeWeight(0.02), 0.76)
        XCTAssertEqual(NTTimeline.sameTimeWeight(-0.01), 0.4)
        XCTAssertEqual(NTTimeline.sameTimeWeight(-0.1), 0.1)
    }

    func testCrossFingerTimeWeights() {
        XCTAssertEqual(NTTimeline.crossTimeWeight(0), 1.0)
        XCTAssertEqual(NTTimeline.crossTimeWeight(-0.1), 0.8)
        XCTAssertEqual(NTTimeline.crossTimeWeight(-0.2), 0.6)
        XCTAssertEqual(NTTimeline.crossTimeWeight(-0.5), 0.1)
    }

    func testSameFingerLinksRunForwardOnly() {
        let t = NTTimeline(touches: [touch(0, [(0, 0, 0), (80, 0, 0.05), (160, 0, 0.1)])], boardWidth: 400, keyPitch: pitch)
        let a = t.points[1], b = t.points[2]
        XCTAssertEqual(t.linkWeight(from: a, to: b), 1.0, accuracy: 0.001)
        XCTAssertEqual(t.linkWeight(from: b, to: a), 0)
    }

    func testCrossFingerLinkRejectedBeyondTheWindowAndAllowance() {
        let first = touch(0, [(0, 0, 0), (10, 0, 0.1)])
        let far = touch(1, [(0, 100, 1.0), (400, 100, 1.5)])   // a ten-key stroke a second later
        let t = NTTimeline(touches: [first, far], boardWidth: 400, keyPitch: pitch)
        let a = t.points.first { $0.touch == 0 && $0.index == 1 }!
        let b = t.points.first { $0.touch == 1 && $0.index == 1 }!
        XCTAssertEqual(t.linkWeight(from: a, to: b), 0)
    }

    func testIdenticalTimestampsGiveTheSameHandsEveryTime() {
        let a = touch(0, [(100, 0, 0), (110, 0, 0.2)]), b = touch(1, [(300, 0, 0), (310, 0, 0.2)])
        let first = hands(NTTimeline(touches: [a, b], boardWidth: 400, keyPitch: pitch))
        let second = hands(NTTimeline(touches: [b, a], boardWidth: 400, keyPitch: pitch))
        XCTAssertEqual(first, second)
    }
}
