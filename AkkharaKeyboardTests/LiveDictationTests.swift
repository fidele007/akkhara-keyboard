import XCTest
@testable import AkkharaKeyboard

@MainActor
final class LiveDictationTests: XCTestCase {
    private let second = [Float](repeating: 0.1, count: 16_000)

    private func eventually(_ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Live transcription did not reach the expected state")
    }

    /// Each decode gets the whole recording so far, and a later one replaces the earlier text.
    func testPreviewsDecodeEverythingSoFarAndReplaceEachOther() async throws {
        var sizes: [Int] = [], text = ""
        let session = LiveDictationSession(text: "") { audio in
            sizes.append(audio.count)
            return sizes.count == 1 ? "សួស្តី" : "សួស្តីអ្នកទាំងអស់គ្នា"
        }
        session.onText = { text = $0 }
        session.append(second)
        try await eventually { text == "សួស្តី" }
        session.append(second)
        try await eventually { text == "សួស្តីអ្នកទាំងអស់គ្នា" }
        await session.finish()
        XCTAssertEqual(sizes, [16_000, 32_000])   // finish reuses the last preview: nothing new to decode
        XCTAssertEqual(text, "សួស្តីអ្នកទាំងអស់គ្នា")
    }

    /// Cancelling during a slow final decode (the keyboard's give-up) releases finish() and keeps the preview.
    func testCancelReleasesFinishAndKeepsPreview() async throws {
        var text = "", calls = 0
        let session = LiveDictationSession(text: "") { _ in
            calls += 1
            if calls == 1 { return "preview" }
            try await Task.sleep(nanoseconds: 60_000_000_000)   // the slow final decode
            return "final"
        }
        session.onText = { text = $0 }
        session.append(second)
        try await eventually { text == "preview" }
        session.append(second)
        let finishing = Task { await session.finish() }
        try await Task.sleep(nanoseconds: 100_000_000)
        session.cancel()
        await finishing.value
        XCTAssertEqual(text, "preview")
    }

    /// Audio that arrives while a decode runs is not queued behind it: the next decode covers all of it.
    func testSlowDecodeDoesNotQueueAndNextDecodeCoversAllAudio() async throws {
        var held: CheckedContinuation<String, Never>?
        var sizes: [Int] = [], text = ""
        let session = LiveDictationSession(text: "Existing") { audio in
            sizes.append(audio.count)
            if sizes.count == 1 { return await withCheckedContinuation { held = $0 } }
            return "all"
        }
        session.onText = { text = $0 }
        session.append(second)
        try await eventually { held != nil }
        session.append(second); session.append(second)
        held?.resume(returning: "first")
        try await eventually { text == "Existing all" }
        await session.finish()
        XCTAssertEqual(sizes, [16_000, 48_000])
        XCTAssertEqual(text, "Existing all")
    }

    func testTooShortRecordingDecodesNothing() async {
        var calls = 0
        let session = LiveDictationSession(text: "") { _ in calls += 1; return "x" }
        session.append([Float](repeating: 0.1, count: 4_000))
        await session.finish()
        XCTAssertEqual(calls, 0)
        XCTAssertFalse(session.recognizedSpeech)
    }

    /// A pause finishes the phrase before it; the next preview covers only what follows.
    func testPauseCommitsThePhraseAndPreviewsOnlyTheRest() async throws {
        var sizes: [Int] = [], text = "", cutOnce = true
        let session = LiveDictationSession(text: "", analyze: { audio in
            guard cutOnce, audio.count >= 48_000 else { return (true, nil) }
            cutOnce = false
            return (true, 32_000)   // the pause is 2 s in
        }) { audio in
            sizes.append(audio.count)
            return ["សួស្តី", "ប្រយោគទីមួយ", "ទីពីរ"][sizes.count - 1]
        }
        session.onText = { text = $0 }
        session.append(second)                       // starts the first preview (16 000)
        session.append(second); session.append(second)   // arrive while it runs
        try await eventually { text == "ប្រយោគទីមួយ ទីពីរ" }
        await session.finish()
        XCTAssertEqual(sizes, [16_000, 32_000, 16_000])   // preview, phrase once, then only the 1 s after it
        XCTAssertEqual(text, "ប្រយោគទីមួយ ទីពីរ")
    }

    func testSilenceIsNeverDecoded() async {
        var calls = 0
        let session = LiveDictationSession(text: "", analyze: { _ in (false, nil) }) { _ in calls += 1; return "x" }
        session.append([Float](repeating: 0, count: 80_000))
        await session.finish()
        XCTAssertEqual(calls, 0)
    }
}
