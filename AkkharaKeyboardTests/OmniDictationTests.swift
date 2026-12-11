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

    /// The Core ML model with the character LM beam writes what PyTorch plus akkhara-asr's Python beam (ctc_lm.py own)
    /// wrote for the same clips, spaces aside. Reads the model and clips from the Mac's disk; skipped where they aren't.
    func testCoreMLModelMatchesPyTorch() throws {
        let home = ProcessInfo.processInfo.environment["SIMULATOR_HOST_HOME"] ?? NSHomeDirectory()
        let model = URL(fileURLWithPath: "\(home)/Projects/akkhara-asr/build/khmer_asr/coreml/omni-khm-base-int8")
        let clips = URL(fileURLWithPath: "\(home)/Sync/Projects/Akkhara Keyboard/gboard_manual/own_voice3")
        guard let context = OmniContext(directory: model),
              let expected = try? String(contentsOf: clips.appendingPathComponent("omnilingual-asr-khm-km-lm.tsv"), encoding: .utf8) else {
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
            let heard = context.transcribe(samples, cancellation: WhisperCancellation()).text.replacingOccurrences(of: " ", with: "")
            print("\(cols[0]) \(heard) | \(cols[2]) (\(Int(context.lastTimings.encode)) ms for \(samples.count / 16) ms)")
            total += 1; same += heard == cols[2] ? 1 : 0
        }
        // int8 Core ML vs fp32 PyTorch may differ by a letter now and then.
        XCTAssertGreaterThanOrEqual(same, total - 3)
    }

    /// CER on all 50 own_voice3 clips (no punctuation, ្ដ = ្ត, as akkhara-asr compares): the base model greedy gets
    /// 7.28 in PyTorch, the Python LM beam 6.71. Skipped where the model or clips aren't on disk.
    func testLanguageModelBeamCER() throws {
        let home = ProcessInfo.processInfo.environment["SIMULATOR_HOST_HOME"] ?? NSHomeDirectory()
        let clips = URL(fileURLWithPath: "\(home)/Sync/Projects/Akkhara Keyboard/gboard_manual/own_voice3")
        guard let context = OmniContext(directory: URL(fileURLWithPath: "\(home)/Projects/akkhara-asr/build/khmer_asr/coreml/omni-khm-base-int8")),
              CTCCharLM.shared != nil,
              let sentences = try? String(contentsOf: clips.appendingPathComponent("sentences.txt"), encoding: .utf8) else {
            throw XCTSkip("no model, LM or clips")
        }
        func plain(_ t: String) -> [Unicode.Scalar] {
            t.replacingOccurrences(of: "្ដ", with: "្ត").unicodeScalars.filter {
                !$0.properties.isWhitespace && !CharacterSet.punctuationCharacters.contains($0) && !"។៕៖".unicodeScalars.contains($0)
            }
        }
        func distance(_ a: [Unicode.Scalar], _ b: [Unicode.Scalar]) -> Int {
            var row = Array(0...b.count)
            for (i, x) in a.enumerated() {
                var next = [i + 1]
                for (j, y) in b.enumerated() { next.append(min(row[j + 1] + 1, next[j] + 1, row[j] + (x == y ? 0 : 1))) }
                row = next
            }
            return row[b.count]
        }
        var errors = 0, letters = 0
        for line in sentences.split(separator: "\n") {
            let parts = line.split(separator: ".", maxSplits: 1)
            guard parts.count == 2, let n = Int(parts[0]) else { continue }
            let file = try AVAudioFile(forReading: clips.appendingPathComponent(String(format: "%02d.wav", n)))
            let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
            try file.read(into: buffer)
            let samples = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
            let reference = plain(String(parts[1]))
            errors += distance(reference, plain(context.transcribe(samples, cancellation: WhisperCancellation()).text))
            letters += reference.count
        }
        let cer = 100 * Double(errors) / Double(letters)
        print("own_voice3 CER with the LM beam: \(cer)% (decode \(Int(context.lastTimings.decode)) ms on the last clip)")
        XCTAssertLessThan(cer, 7.3)
    }
}
