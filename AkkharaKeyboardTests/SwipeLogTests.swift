import XCTest

final class SwipeLogTests: XCTestCase {

    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("swipe-log-\(UUID().uuidString).jsonl")
    }

    func testAStrokeDecodeRecordsEveryFingersPathRelativeToTheFirstTouch() {
        let strokes = [SwipeStroke(points: [CGPoint(x: 10.04, y: 20), CGPoint(x: 30, y: 20)], times: [100.0, 100.2]),
                       SwipeStroke(points: [CGPoint(x: 50, y: 60)], times: [100.15])]
        let event = SwipeLog.decoded(id: "a", language: "khmer", page: "normal", board: CGSize(width: 402, height: 244),
                                     pitch: 36.04, strokes: strokes, path: [], pathTimes: [],
                                     taps: [SwipeStroke(points: [CGPoint(x: 70, y: 80)], times: [100.3])],
                                     fingers: 3, turns: false, words: ["x", "y"])
        XCTAssertEqual(event.mode, "strokes")
        XCTAssertEqual(event.strokes?[0][0], [10, 20, 0])
        XCTAssertEqual(event.strokes?[0][1], [30, 20, 0.2])
        XCTAssertEqual(event.strokes?[1][0], [50, 60, 0.15])
        XCTAssertEqual(event.taps, [[70, 80, 0.3]])
        XCTAssertNil(event.path)
        XCTAssertEqual(event.pitch, 36)
    }

    func testAMergedDecodeRecordsTheOnePathItSaw() {
        let event = SwipeLog.decoded(id: "b", language: "english", page: "shift", board: CGSize(width: 100, height: 50),
                                     pitch: 10, strokes: [], path: [CGPoint(x: 1, y: 2), CGPoint(x: 3, y: 4)],
                                     pathTimes: [5, 5.5], taps: [], fingers: 2, turns: true, words: [])
        XCTAssertEqual(event.mode, "merged")
        XCTAssertEqual(event.path, [[1, 2, 0], [3, 4, 0.5]])
        XCTAssertNil(event.strokes)
        XCTAssertEqual(event.turns, true)
    }

    func testEventsRoundTripThroughTheFileAndAPickPairsWithItsDecode() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        var decoded = SwipeLog.Event(kind: .decoded, id: "z", time: SwipeLog.now())
        decoded.words = ["one", "two"]
        var picked = SwipeLog.Event(kind: .picked, id: "z", time: SwipeLog.now())
        picked.picked = "two"
        picked.rank = 1
        SwipeLog.append(decoded, to: url)
        SwipeLog.append(picked, to: url)
        let read = SwipeLog.events(at: url)
        XCTAssertEqual(read.map(\.kind), [.decoded, .picked])
        XCTAssertEqual(read[1].id, read[0].id)
        XCTAssertEqual(read[1].rank, 1)
    }

    func testAFullLogKeepsItsNewerHalf() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        var event = SwipeLog.Event(kind: .decoded, id: "0", time: SwipeLog.now())
        event.words = [String(repeating: "x", count: 200_000)]
        for index in 0 ..< 20 {
            event.id = String(index)
            SwipeLog.append(event, to: url)
        }
        let ids = SwipeLog.events(at: url).map(\.id)
        XCTAssertLessThan(ids.count, 20, "the log never trimmed")
        XCTAssertEqual(ids.last, "19", "the newest event was dropped")
        XCTAssertLessThanOrEqual(try Data(contentsOf: url).count, SwipeLog.maxBytes)
    }
}
