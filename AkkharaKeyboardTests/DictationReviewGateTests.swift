import XCTest
@testable import AkkharaKeyboard

final class DictationReviewGateTests: XCTestCase {
    func testReplacingOnlyKhmerVowelPreservesItsBaseConsonant() {
        let evidence = DictationReviewEvidence(text: "អូ", tokens: [.init(location: 0, length: 2, probability: 0.1)], candidates: [
            .init(text: "អូ", acoustic: 0), .init(text: "អរ", acoustic: -1), .init(text: "អក", acoustic: -1)])
        XCTAssertEqual(DictationReviewGate.suggestions(evidence, words: [NSRange(location: 0, length: 2)], neural: [0, 10, 1]),
                       [.init(range: NSRange(location: 0, length: 2), replacement: "អរ")])
    }

    func testMalformedEvidenceFallsBackWithoutOverflowOrSuggestions() {
        let reading = DictationReviewEvidence(text: "ក", tokens: [
            .init(location: 1, length: Int.max, probability: 0.1)], candidates: [
                .init(text: "ក", acoustic: 0), .init(text: "ខ", acoustic: -1), .init(text: "គ", acoustic: -1)])
        XCTAssertTrue(DictationReviewGate.suggestions(reading, words: [NSRange(location: 0, length: 1)], neural: [0, 10, 1]).isEmpty)
        var stale = reading
        stale.start = -1
        XCTAssertTrue(DictationReviewGate.suggestions(stale, words: [NSRange(location: 0, length: 1)], neural: [0, 10, 1]).isEmpty)
        XCTAssertNil(DictationReviewBeam.decode([.nan, .nan], frames: 1, pieces: ["", "ក"]))
    }

    func testSentenceScoringMatchesSeparateReadingsAndResetsAtBoundaries() throws {
        let model = try XCTUnwrap(NeuralLM.khmer)
        let first = ["ខ្ញុំ", "ទៅ", "ផ្សារ"], second = ["ថ្ងៃនេះ", "ក្តៅ"]
        let batched = try XCTUnwrap(model.sentenceScores([[first], [second], [first, second]]))
        let one = try XCTUnwrap(model.sentenceScores([[first]])).first!
        let two = try XCTUnwrap(model.sentenceScores([[second]])).first!
        XCTAssertEqual(batched[0], one, accuracy: 0.15)
        XCTAssertEqual(batched[1], two, accuracy: 0.15)
        XCTAssertEqual(batched[2], one + two, accuracy: 0.25)
        XCTAssertTrue(batched.allSatisfy { $0.isFinite && $0 < 0 })
        let unknown = try XCTUnwrap(model.sentenceScores([[["<unk>", "គុណ"]], [["__missing_vocabulary_word__", "គុណ"]]]))
        XCTAssertEqual(unknown[0], unknown[1], accuracy: 0.01, "Unknown spans must use reserved ID 2, as the offline experiment does")
    }

    func testBeamSumsAlignmentsAndHandlesBlankSeparatedRepeats() throws {
        let probabilities: [Double] = [0.3, 0.5, 0.2, 0.6, 0.1, 0.3, 0.2, 0.5, 0.3, 0.3, 0.4, 0.3]
        var expected: [[Int]: Double] = [:]
        for a in 0..<3 { for b in 0..<3 { for c in 0..<3 { for d in 0..<3 {
            let path = [a, b, c, d]
            let collapsed = path.enumerated().filter { $0.element != 0 && ($0.offset == 0 || path[$0.offset - 1] != $0.element) }.map(\.element)
            let p = path.enumerated().reduce(1.0) { $0 * probabilities[$1.offset * 3 + $1.element] }
            expected[collapsed, default: 0] += p
        } } } }
        for (sequence, probability) in expected {
            let value = DictationReviewBeam.forward(probabilities.map(log), frames: 4, vocabulary: 3, sequence: sequence)
            XCTAssertEqual(exp(value), probability, accuracy: 1e-12)
        }
        let repeatLogits: [Float] = [0, 8, 8, 0, 0, 8]
        let evidence = try XCTUnwrap(DictationReviewBeam.decode(repeatLogits, frames: 3, pieces: ["", "ក"]))
        XCTAssertEqual(evidence.text, "កក")
        XCTAssertEqual(evidence.tokens.count, 2)
        XCTAssertNil(DictationReviewBeam.decode(repeatLogits, frames: 3, pieces: ["", "ក"], cancelled: { true }))
    }

    func testCombinedGateProtectsConfidentWordsAndRequiresNeuralRivalMargin() {
        var evidence = DictationReviewEvidence(text: "កខ", tokens: [.init(location: 0, length: 1, probability: 0.2),
                                                                  .init(location: 1, length: 1, probability: 0.99)], candidates: [
            .init(text: "កខ", acoustic: 0), .init(text: "គខ", acoustic: -1),
            .init(text: "ឃខ", acoustic: -1), .init(text: "កគ", acoustic: -1)])
        let words = [NSRange(location: 0, length: 1), NSRange(location: 1, length: 1)]
        let found = DictationReviewGate.suggestions(evidence, words: words, neural: [0, 10, 2, 100])
        XCTAssertEqual(found, [.init(range: words[0], replacement: "គ")])
        XCTAssertTrue(DictationReviewGate.suggestions(evidence, words: words, neural: [0, 10, 9, 100]).isEmpty)
        evidence.tokens[0].probability = 0.9
        XCTAssertTrue(DictationReviewGate.suggestions(evidence, words: words, neural: [0, 10, 2, 100]).isEmpty)
    }

    func testInsertionBoundaryLocksAndSupplementaryUnicodeOffsets() {
        // The emoji is not stripped by CER cleaning. A suggestion after it must
        // use UTF-16 offset 2, not Unicode-scalar offset 1.
        let evidence = DictationReviewEvidence(start: 5, text: "😀កខ", tokens: [
            .init(location: 0, length: 2, probability: 0.99), .init(location: 2, length: 1, probability: 0.1),
            .init(location: 3, length: 1, probability: 0.99)], candidates: [
                .init(text: "😀កខ", acoustic: 0), .init(text: "😀គខ", acoustic: -1), .init(text: "😀ឃខ", acoustic: -1)])
        let words = [NSRange(location: 0, length: 2), NSRange(location: 2, length: 1), NSRange(location: 3, length: 1)]
        XCTAssertEqual(DictationReviewGate.suggestions(evidence, words: words, neural: [0, 10, 2]),
                       [.init(range: NSRange(location: 7, length: 1), replacement: "គ")])
        var inserted = evidence
        inserted.candidates[1].text = "😀កគខ"
        XCTAssertTrue(DictationReviewGate.suggestions(inserted, words: words, neural: [0, 10, 2]).isEmpty)
    }

    @MainActor func testSettingDefaultsOffAndEvidenceSurvivesResultDelivery() throws {
        let defaults = try XCTUnwrap(SharedStore.defaults)
        let previous = defaults.object(forKey: "experimentalDictationSuggestions")
        defer { defaults.set(previous, forKey: "experimentalDictationSuggestions") }
        defaults.removeObject(forKey: "experimentalDictationSuggestions")
        XCTAssertFalse(SharedStore.experimentalDictationSuggestions)
        let evidence = AkkharaKeyboard.DictationReviewEvidence(text: "ក", tokens: [.init(location: 0, length: 1, probability: 0.2)], candidates: [.init(text: "ក", acoustic: -1)])
        let id = DictationLink.deliver("ក", reviewEvidence: [evidence])
        let received = try XCTUnwrap(DictationLink.takeResult())
        XCTAssertEqual(received.id, id)
        XCTAssertEqual(received.text, "ក")
        XCTAssertEqual(received.reviewEvidence, [evidence])
        XCTAssertNil(DictationLink.takeResult())
    }
}
