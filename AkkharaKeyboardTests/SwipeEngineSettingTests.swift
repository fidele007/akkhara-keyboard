import XCTest
@testable import AkkharaKeyboard

final class SwipeEngineSettingTests: XCTestCase {
    func testSwipeEngineDefaultsToCurrentAndRoundTrips() throws {
        let defaults = try XCTUnwrap(SharedStore.defaults)
        defaults.removeObject(forKey: "key_swipe_engine")
        XCTAssertEqual(SharedStore.swipeEngine, .current)
        SharedStore.swipeEngine = .nintype
        XCTAssertEqual(SharedStore.swipeEngine, .nintype)
        defaults.set("nonsense", forKey: "key_swipe_engine")
        XCTAssertEqual(SharedStore.swipeEngine, .current, "an unknown value falls back to Current")
        defaults.removeObject(forKey: "key_swipe_engine")
    }
}
