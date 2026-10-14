import XCTest

final class TypingLogTests: XCTestCase {
    private func event(_ typed: String) -> TypingLog.Event {
        TypingLog.Event(kind: .applied, time: "t", language: "km", typed: typed, correction: "ជីវិត",
                        run: "មាន" + typed, prevOne: "<s>", prevTwo: "<s>")
    }

    func testEventsAreAppendedAndReadBack() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        TypingLog.append(event("ជិវិត"), to: url)
        TypingLog.append(event("ជីវិធ"), to: url)
        XCTAssertEqual(TypingLog.events(at: url).map(\.typed), ["ជិវិត", "ជីវិធ"])
    }

    func testAFullLogKeepsItsNewerHalf() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        // Same-length lines, enough to pass the cap.
        let line = try JSONEncoder().encode(event(String(format: "%08d", 0))).count + 1
        let count = TypingLog.maxBytes / line + 10
        for i in 0..<count { TypingLog.append(event(String(format: "%08d", i)), to: url) }
        let events = TypingLog.events(at: url)
        XCTAssertLessThanOrEqual(try Data(contentsOf: url).count, TypingLog.maxBytes)
        XCTAssertEqual(events.last?.typed, String(format: "%08d", count - 1))
        XCTAssertLessThan(events.count, count)
    }
}
