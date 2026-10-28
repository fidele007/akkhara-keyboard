import AVFoundation
import XCTest
@testable import AkkharaKeyboard

final class OmniDictationTests: XCTestCase {
    /// Spaces collapse, and a cluster the model was unsure of is marked over its whole length.
    func testTranscriptJoinsClustersAndMarksUnsureOnes() {
        let t = OmniContext.transcript(of: [(" ", 0.9), ("សួ", 0.9), ("ស្តី", 0.3), (" ", 0.9), (" ", 0.9), ("បង", 0.99), (" ", 0.9)])
        XCTAssertEqual(t.text, "សួស្តី បង")
        XCTAssertEqual(t.unsure, [DictationLink.Unsure(range: NSRange(location: 2, length: 4), instead: "")])
    }

    /// The Core ML model in the simulator writes what PyTorch wrote for the same clips (akkhara-asr eval_other.py
    /// omni km=1). Reads the model and clips from the Mac's disk; skipped where they aren't.
    func testCoreMLModelMatchesPyTorch() throws {
        let home = ProcessInfo.processInfo.environment["SIMULATOR_HOST_HOME"] ?? NSHomeDirectory()
        let model = URL(fileURLWithPath: "\(home)/Projects/akkhara-asr/build/khmer_asr/coreml/omni-khm-base-int8")
        let clips = URL(fileURLWithPath: "\(home)/Sync/Projects/Akkhara Keyboard/gboard_manual/own_voice3")
        guard let context = OmniContext(directory: model),
              let expected = try? String(contentsOf: clips.appendingPathComponent("omnilingual-asr-khm-km.tsv"), encoding: .utf8) else {
            throw XCTSkip("no model or clips at \(model.path)")
        }
        var same = 0, total = 0
        for line in expected.split(separator: "\n").dropFirst().prefix(10) {
            let cols = line.split(separator: "\t", omittingEmptySubsequences: false)
            let file = try AVAudioFile(forReading: clips.appendingPathComponent("\(cols[0]).wav"))
            let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
            try file.read(into: buffer)
            XCTAssertEqual(file.processingFormat.sampleRate, 16_000)
            let samples = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
            let heard = context.transcribe(samples, cancellation: WhisperCancellation()).text
            print("\(cols[0]) \(heard) | \(cols[2]) (\(Int(context.lastTimings.encode)) ms for \(samples.count / 16) ms)")
            total += 1; same += heard == cols[2] ? 1 : 0
        }
        // fp16 Core ML vs fp32 PyTorch may differ by a letter now and then.
        XCTAssertGreaterThanOrEqual(same, total - 2)
    }
}
