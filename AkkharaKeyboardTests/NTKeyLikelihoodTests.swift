import XCTest

final class NTKeyLikelihoodTests: XCTestCase {
    private let pitch: CGFloat = 40
    private let key = CGPoint(x: 100, y: 100)

    private func likelihood(_ dx: CGFloat, _ dy: CGFloat, heading: CGVector? = nil, speed: CGFloat = 1) -> Double {
        ntKeyLikelihood(point: CGPoint(x: key.x + dx, y: key.y + dy), key: key, keyPitch: pitch, heading: heading, speed: speed)
    }

    func testPointOnTheKeyCentreIsOne() {
        XCTAssertEqual(likelihood(0, 0, speed: 0.5), 1.0, accuracy: 0.001)
    }

    func testOvershootAlongTheHeadingIsForgivenMoreThanAcrossIt() {
        let along = likelihood(24, 0, heading: CGVector(dx: 1, dy: 0))
        let across = likelihood(24, 0, heading: CGVector(dx: 0, dy: 1))
        XCTAssertGreaterThan(along, across)
    }

    func testSlowFingerBoostsTheLikelihood() {
        XCTAssertGreaterThan(likelihood(20, 0, speed: 0.1), likelihood(20, 0, speed: 3))
    }

    func testPointFarFromTheKeyIsZero() {
        XCTAssertEqual(likelihood(200, 0), 0)
    }

    func testVerticalMissIsForgivenByTheDeadZone() {
        XCTAssertGreaterThan(likelihood(0, 30, speed: 3), likelihood(30, 0, speed: 3))
    }
}
