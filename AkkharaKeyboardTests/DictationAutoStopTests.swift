import XCTest
@testable import AkkharaKeyboard

final class DictationAutoStopTests: XCTestCase {
    private let second = [Float](repeating: 0.001, count: 16_000)   // -60 dB
    private let voice = (0..<16_000).map { Float(sin(Double($0) / 8)) * 0.1 }   // about -23 dB

    func testStopsAfterLongSilence() {
        var stop = DictationAutoStop()
        for _ in 0..<29 { XCTAssertFalse(stop.hears(second)) }
        XCTAssertTrue(stop.hears(second))
    }

    func testSpeechResetsTheSilence() {
        var stop = DictationAutoStop()
        for _ in 0..<20 { XCTAssertFalse(stop.hears(second)) }
        XCTAssertFalse(stop.hears(voice))
        for _ in 0..<20 { XCTAssertFalse(stop.hears(second)) }
    }

    func testStopsAtTheLengthLimitEvenWhileTalking() {
        var stop = DictationAutoStop()
        for _ in 0..<599 { XCTAssertFalse(stop.hears(voice)) }
        XCTAssertTrue(stop.hears(voice))
    }
}
