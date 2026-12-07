import XCTest

/// The rule that separates a swipe from the vertical flick that types a key's
/// sub-label. Both start as a drag off a key, so this boolean is the whole
/// difference between typing ឈ and starting to swipe a word.
final class SwipeGestureTests: XCTestCase {

    private let bounds = CGRect(x: 0, y: 0, width: 36, height: 48)
    private var start: CGPoint { CGPoint(x: 18, y: 24) }

    private func promote(dx: CGFloat, dy: CGFloat, hasSubLabel: Bool = true) -> Bool {
        Key.shouldPromoteToSwipe(point: CGPoint(x: start.x + dx, y: start.y + dy),
                                 start: start, bounds: bounds, hasSubLabel: hasSubLabel)
    }

    func testSmallWobbleIsNeitherFlickNorSwipe() {
        XCTAssertFalse(promote(dx: 3, dy: 2))
        XCTAssertFalse(Key.isFlick(dx: 3, dy: 2, keyHeight: bounds.height))
    }

    func testDominantVerticalDragStaysAFlick() {
        // Far enough to leave the key, but vertical — the sub-label gesture.
        XCTAssertTrue(Key.isFlick(dx: 2, dy: 30, keyHeight: bounds.height))
        XCTAssertFalse(promote(dx: 2, dy: 30), "a flick must never become a swipe")
    }

    func testHorizontalDragLeavingTheKeyBecomesASwipe() {
        XCTAssertFalse(Key.isFlick(dx: 80, dy: 4, keyHeight: bounds.height))
        XCTAssertTrue(promote(dx: 80, dy: 4))
    }

    func testDragStillInsideTheKeyIsNotYetASwipe() {
        XCTAssertTrue(bounds.contains(CGPoint(x: start.x + 10, y: start.y + 2)))
        XCTAssertFalse(promote(dx: 10, dy: 2))
    }

    func testDiagonalDragLeavingTheKeyBecomesASwipe() {
        // |dx| > |dy| so isFlick is false; it leaves the key, so it swipes.
        XCTAssertTrue(promote(dx: 70, dy: 45))
    }

    func testKeysWithoutASubLabelSwipeOnAnyDirectionThatLeavesTheKey() {
        // English keys have no sub-label, so nothing is reserved for the flick
        // and a downward drag off the key is a swipe.
        XCTAssertTrue(promote(dx: 2, dy: 80, hasSubLabel: false))
    }

    func testTapRollingJustOffTheKeyEdgeIsNotASwipe() {
        // Touched 2pt from the right edge, rolled 5pt: outside the key, but a
        // tap on the system keyboard.
        let nearEdge = CGPoint(x: 34, y: 24)
        XCTAssertFalse(Key.shouldPromoteToSwipe(point: CGPoint(x: 39, y: 25), start: nearEdge,
                                                bounds: bounds, hasSubLabel: false))
    }

    func testSlideOfOneKeyWidthIsStillATap() {
        // A fast tap that slides a key's width on lift-off leaves the key but
        // has not travelled far enough to be a word gesture.
        XCTAssertFalse(promote(dx: 40, dy: 4))
        XCTAssertFalse(promote(dx: 2, dy: 40, hasSubLabel: false))
    }

    func testLongFlickDownStaysAFlick() {
        // Logged on a device: Khmer flicks ran 2.9-3.2 key widths (about two
        // rows) and were promoted to swipes.
        XCTAssertFalse(promote(dx: 3, dy: 115))
        XCTAssertFalse(promote(dx: 6, dy: 125))
    }

    func testFastFlickOvershootingTheKeyStaysAFlick() {
        // A quick flick often reports its first move a full key height away,
        // or leaves a key touched near its edge before the flick threshold.
        XCTAssertFalse(promote(dx: 2, dy: -60))
        XCTAssertFalse(promote(dx: 0, dy: 60))
        XCTAssertFalse(promote(dx: 1, dy: -26))
    }

    func testVerticalDragPastThreeRowsBecomesASwipe() {
        XCTAssertTrue(promote(dx: 2, dy: -150))
        XCTAssertTrue(promote(dx: 0, dy: 150))
    }

    func testMinTurnsFromPendingFlickIntoSwipe() {
        // NiDA: ម and ិ share a column two rows apart; ន is beside ម.
        let peak: CGFloat = -96
        XCTAssertFalse(promote(dx: 0, dy: peak))
        XCTAssertTrue(Key.shouldPromoteToSwipe(
            point: CGPoint(x: start.x, y: start.y - 72), start: start,
            bounds: bounds, hasSubLabel: true, verticalPeak: peak))
        // Remains recognizable even once net travel drops below two widths.
        XCTAssertTrue(Key.shouldPromoteToSwipe(
            point: CGPoint(x: start.x - 36, y: start.y), start: start,
            bounds: bounds, hasSubLabel: true, verticalPeak: peak))
    }

    func testSmallReboundAtEndOfLongFlickStaysFlick() {
        XCTAssertFalse(Key.shouldPromoteToSwipe(
            point: CGPoint(x: start.x + 2, y: start.y - 90), start: start,
            bounds: bounds, hasSubLabel: true, verticalPeak: -96))
        XCTAssertFalse(Key.shouldPromoteToSwipe(
            point: CGPoint(x: start.x + 2, y: start.y + 110), start: start,
            bounds: bounds, hasSubLabel: true, verticalPeak: 120))
    }

    func testDownThenUpCanAlsoBecomeASwipe() {
        XCTAssertTrue(Key.shouldPromoteToSwipe(
            point: CGPoint(x: start.x, y: start.y + 72), start: start,
            bounds: bounds, hasSubLabel: true, verticalPeak: 96))
    }

    func testUpOntoTheLetterAboveSwipes() {
        // ដ straight up to េ: one row, short of the two-width travel.
        func up(_ dy: CGFloat, letterAbove: Bool) -> Bool {
            Key.shouldPromoteToSwipe(point: CGPoint(x: start.x, y: start.y - dy), start: start,
                                     bounds: bounds, hasSubLabel: true, verticalPeak: -dy, letterAbove: letterAbove)
        }
        XCTAssertTrue(up(bounds.height, letterAbove: true))
        XCTAssertFalse(up(bounds.height * 0.8, letterAbove: true), "a short flick stays")
        XCTAssertFalse(up(bounds.height * 1.5, letterAbove: false), "top row: ្រ flicks")
    }
}
