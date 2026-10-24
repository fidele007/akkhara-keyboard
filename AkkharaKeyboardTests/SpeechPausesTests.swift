import XCTest
@testable import AkkharaKeyboard

final class SpeechPausesTests: XCTestCase {
    private static let wav = "\(ProcessInfo.processInfo.environment["SIMULATOR_HOST_HOME"] ?? NSHomeDirectory())/Projects/akkhara-asr/build/khmer_asr/wav16/openslr42/khm_6444_4201513609.wav"

    private func speech() throws -> [Float] {
        try XCTSkipUnless(FileManager.default.fileExists(atPath: Self.wav), "needs the akkhara-asr checkout")
        // Real Khmer speech from the akkhara-asr checkout; 16 kHz mono Int16 after a 44-byte header.
        let data = try XCTUnwrap(FileManager.default.contents(atPath: Self.wav), "needs the akkhara-asr checkout") // skipped below when absent
        return data.dropFirst(44).withUnsafeBytes { Array($0.bindMemory(to: Int16.self)).map { Float($0) / 32768 } }
    }

    func testFindsThePauseBetweenTwoUtterances() throws {
        let voice = try speech()
        let silence = [Float](repeating: 0, count: 24_000)   // 1.5 s
        guard let pauses = SpeechPauses() else { return XCTFail("silero-vad.bin is not bundled") }
        let found = pauses.analyze(voice + silence + voice)
        XCTAssertTrue(found.speech)
        let cut = try XCTUnwrap(found.cut, "no pause found")
        print("VAD: voice \(voice.count) samples, cut \(cut)")
        XCTAssertTrue(cut > voice.count - 8_000 && cut < voice.count + 24_000, "cut \(cut) is not in the pause")
    }

    func testSilenceHasNoSpeech() throws {
        let pauses = try XCTUnwrap(SpeechPauses())
        let found = pauses.analyze([Float](repeating: 0, count: 48_000))
        XCTAssertFalse(found.speech)
        XCTAssertNil(found.cut)
    }
}
