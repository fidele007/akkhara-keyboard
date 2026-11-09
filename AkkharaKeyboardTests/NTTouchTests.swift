import XCTest

final class NTTouchTests: XCTestCase {
    private let pitch: CGFloat = 40

    private func touch(_ points: [(CGFloat, CGFloat, Double)]) -> NTTouch {
        NTTouch(stroke: SwipeStroke(points: points.map { CGPoint(x: $0.0, y: $0.1) }, times: points.map { $0.2 }), id: 0)
    }

    func testShortFastTouchIsASimpleTap() {
        XCTAssertTrue(touch([(10, 10, 0), (11, 10, 0.07)]).isSimpleTap(keyPitch: pitch))
        XCTAssertTrue(touch([(10, 10, 0)]).isSimpleTap(keyPitch: pitch), "a one-point stroke is how taps arrive")
    }

    func testLongHeldTouchIsNotASimpleTap() {
        XCTAssertFalse(touch([(10, 10, 0), (11, 10, 0.3)]).isSimpleTap(keyPitch: pitch))
    }

    func testTouchThatTravelledMoreThanAKeyAndAHalfIsNotASimpleTap() {
        XCTAssertFalse(touch([(10, 10, 0), (80, 10, 0.05)]).isSimpleTap(keyPitch: pitch))
    }

    func testCharCountFromDwellFollowsTheNotesCurve() {
        XCTAssertEqual(NTTouch.charCount(dwell: 0.05), 0.6, accuracy: 0.001)
        XCTAssertEqual(NTTouch.charCount(dwell: 0.1), 1.0, accuracy: 0.001)
        XCTAssertEqual(NTTouch.charCount(dwell: 0.15), 1.5, accuracy: 0.001)
        XCTAssertEqual(NTTouch.charCount(dwell: 0.5), 2.0, accuracy: 0.001)
    }

    func testDwellIsTheTimeSpentNearAPoint() {
        let t = touch([(0, 0, 0), (60, 0, 0.1), (61, 0, 0.2), (62, 0, 0.3), (120, 0, 0.4)])
        XCTAssertEqual(t.dwellSeconds(at: 2, keyPitch: pitch), 0.2, accuracy: 0.001)
        XCTAssertEqual(t.dwellSeconds(at: 0, keyPitch: pitch), 0, accuracy: 0.001)
    }

    func testSpeedsAreKeyWidthsPerSecond() {
        let t = touch([(0, 0, 0), (40, 0, 0.1), (80, 0, 0.2)])
        XCTAssertEqual(t.speeds(keyPitch: pitch)[1], 10, accuracy: 0.001)
    }
}
