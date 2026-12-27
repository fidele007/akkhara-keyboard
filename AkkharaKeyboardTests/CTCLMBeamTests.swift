import XCTest
@testable import AkkharaKeyboard

final class CTCLMBeamTests: XCTestCase {
    /// A tiny LM in ctc-char-lm.tsv's format: after a line start, ក is far likelier than ខ.
    private let tiny = """
    #order\t3
    ^\t100
    $\t100
    ក\t90
    ខ\t10
    ^ក\t90
    ^ខ\t1
    កក\t5
    ក$\t80
    ខ$\t9
    """

    /// Frames of logits over ["<pad>", "ក", "ខ", " "]: the audio slightly prefers ខ, then a blank.
    private let logits: [Float] = [-5, 0.0, 0.2, -9,
                                   5, -5, -5, -9]
    private let pieces = ["<pad>", "ក", "ខ", " "]

    func testLanguageModelOverturnsAWeakAcousticChoice() throws {
        let lm = try XCTUnwrap(CTCCharLM(tiny))
        // greedy: the best cluster per frame
        XCTAssertEqual(logits[2] > logits[1], true)
        let out = logits.withUnsafeBufferPointer {
            CTCLMBeam.decode($0, frames: 2, allowed: [true, true, true, true], pieces: pieces, lm: lm)
        }
        XCTAssertEqual(out?.map(\.id), [1])
        XCTAssertEqual(try XCTUnwrap(out?.first).p, 0.45, accuracy: 0.05)  // ក's probability in frame 0
    }

    func testRepeatedClustersMergeAndBlankSeparatesThem() throws {
        let lm = try XCTUnwrap(CTCCharLM(tiny))
        let a: [Float] = [-9, 5, -9, -9,  -9, 5, -9, -9,  5, -9, -9, -9,  -9, 5, -9, -9]  // ក ក blank ក
        let out = a.withUnsafeBufferPointer {
            CTCLMBeam.decode($0, frames: 4, allowed: [true, true, true, true], pieces: pieces, lm: lm)
        }
        XCTAssertEqual(out?.map(\.id), [1, 1])
        let starts = a.withUnsafeBufferPointer {
            DictationTiming.align([1, 1], logits: $0, frames: 4, vocabulary: 4)
        }
        XCTAssertEqual(starts, [0, 3])
    }

    func testTimingFollowsBeamLabelsAndCollapsedSpaces() {
        let pieces = ["", "ខ្ញុំ", " "]
        let ids = [2, 1, 2, 2, 1, 2]
        let labels = [2, 1, 2, 0, 2, 1, 2]
        let scores: [Float] = labels.flatMap { label in pieces.indices.map { $0 == label ? Float(8) : -8 } }
        scores.withUnsafeBufferPointer {
            let times = DictationTiming.milliseconds(ids, pieces: pieces, logits: $0, frames: labels.count)
            XCTAssertEqual(times, [20, 20, 20, 20, 20, 100, 100, 100, 100, 100, 100])
            XCTAssertTrue(DictationTiming.align([1, 1], logits: $0, frames: labels.count, vocabulary: 3,
                                                cancelled: { true }).isEmpty)
        }
    }

    func testBundledModelLoadsAndKnowsCommonKhmer() throws {
        guard let lm = CTCCharLM.shared else { throw XCTSkip("ctc-char-lm.tsv isn't bundled") }
        var scorer = CTCCharLM.Scorer(lm)
        let word = Array("ខ្ញុំ".unicodeScalars).map { lm.code($0) }
        let junk = Array("ខ្ញុំ".unicodeScalars.reversed()).map { lm.code($0) }
        XCTAssertGreaterThan(scorer.score([lm.start], word), scorer.score([lm.start], junk))
    }
}
