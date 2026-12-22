import CoreML
import XCTest
@testable import AkkharaKeyboard

final class NeuralLMTests: XCTestCase {

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    /// Wall-clock cost of the real-word check as a sentence is typed (each
    /// word judged once the next is typed, every known slip a candidate).
    /// Prints the timings; the model's own phases log under category NeuralLM.
    func testRealWordCheckCost() throws {
        let model = try loadModel()
        var lines: [String] = []
        TimingLog.sink = { lines.append($0) }
        defer { TimingLog.sink = nil }
        let words = NeuralLM.tokens(in: "I would like to schedule the meeting for tomorrow afternoon because everyone is available then")
        var times: [(String, Int, Double)] = []
        for i in 0..<words.count - 1 {
            let candidates = Array(NeuralLM.oneSlips(of: words[i]).filter(model.knows).sorted().prefix(63))
            let start = DispatchTime.now().uptimeNanoseconds
            _ = model.replacement(for: words[i], candidates: candidates, left: Array(words[..<i]), next: words[i + 1])
            times.append((words[i], candidates.count, Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6))
        }
        for t in times { print(String(format: "SPEED %@ (%d candidates): %.1f ms", t.0, t.1, t.2)) }
        XCTAssertTrue(lines.contains { $0.hasPrefix("neural replacement:") && $0.contains("lock wait") })
        XCTAssertTrue(lines.contains { $0.hasPrefix("  step batch") && $0.contains("predict") })
        print(String(format: "SPEED mean %.1f ms, max %.1f ms", times.map(\.2).reduce(0, +) / Double(times.count), times.map(\.2).max()!))
    }

    func testOneSlipsMatchTheBenchmarkEdits() {
        let slips = NeuralLM.oneSlips(of: "form")
        for word in ["from", "for", "firm", "fork", "dorm", "formn", "fofm"] {
            XCTAssertTrue(slips.contains(word), word)
        }
        // a and o aren't neighbouring keys, and the word itself isn't a slip.
        XCTAssertFalse(slips.contains("farm"))
        XCTAssertFalse(slips.contains("form"))
        XCTAssertEqual(NeuralLM.oneSlips(of: "a"), ["q", "w", "s", "z", "aa", "aq", "qa", "aw", "wa", "as", "sa", "az", "za"])
    }

    func testTokensFollowTheTrainingText() {
        XCTAssertEqual(NeuralLM.tokens(in: "Don’t buy 3.5 kg of long-term stock, OK? "),
                       ["don't", "buy", "<num>", "kg", "of", "long-term", "stock", "ok"])
        XCTAssertEqual(NeuralLM.tokens(in: ""), [])
    }

    func testFixesRealWordSlipsGivenTheNextWord() throws {
        let model = try loadModel()
        let cases: [(sentence: String, word: String, next: String, expected: String?)] = [
            ("i came home", "form", "the", "from"),
            ("i am going", "too", "the", "to"),
            ("i would like", "yo", "go", "to"),
            ("i will", "bee", "there", "be"),
            ("i'll be", "tight", "back", "right"),
            // Only once Ill is I'll (CorrectionRanker.realWordCorrection).
            ("ill be", "tight", "back", nil),
            // Correct words stay.
            ("i came home", "from", "the", nil),
            ("please fill in the", "form", "and", nil),
            ("the meeting is", "on", "monday", nil),
            ("you can", "ask", "him", nil),
            ("i don't", "know", "what", nil),
            // A word the model doesn't know is the spell checker's (ot → to).
            ("i want", "ot", "go", nil),
        ]
        for c in cases {
            let candidates = NeuralLM.oneSlips(of: c.word).filter(model.knows).sorted()
            let fixed = model.replacement(for: c.word, candidates: candidates,
                                          left: NeuralLM.tokens(in: c.sentence), next: c.next)
            XCTAssertEqual(fixed, c.expected, "\(c.sentence) [\(c.word)] \(c.next)")
        }
    }

    /// The 600 sentences of tools/neural_lm/side_by_side, judged as the
    /// keyboard does (each word once the next is typed, at 300×): 109 of
    /// 300 slips fixed, 3 other words broken in them and 7 of 3,491 clean
    /// words changed (Apple's keyboard: 90, 65 and 47). Core ML computes in
    /// 16-bit floats, so a borderline case or two may land the other way.
    func testMatchesThePythonBenchmarkOnWholeSentences() throws {
        let model = try loadModel()
        let path = Self.root.appendingPathComponent("AkkharaKeyboardExtension/akkhara.sqlite").path
        let dictionary = try XCTUnwrap(AkkharaDictionary(path: path), "akkhara.sqlite not readable at \(path)")
        let cases = try String(contentsOf: Self.root.appendingPathComponent(
            "tools/neural_lm/side_by_side/keyboard_cases.tsv"), encoding: .utf8)
        func known(_ word: String) -> Bool { model.knows(word) && (dictionary.counts(for: [word], gram: 1,
            lang: AkkharaDictionary.langEnglish)[word] ?? 0) > 0 }

        var fixed = 0, broken = 0, changed = 0
        for line in cases.split(separator: "\n").dropFirst() {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            let (kind, slip, typed, expected) = (fields[1], Int(fields[2]) ?? -1,
                                                 fields[3].split(separator: " ").map(String.init),
                                                 fields[4].split(separator: " ").map(String.init))
            let lower = typed.map { $0.lowercased() }
            for j in 0..<(typed.count - 1) {
                let word = typed[j]
                // Capitalised words mid-sentence (names) are never touched.
                guard j == 0 || word == lower[j], word.allSatisfy(\.isLetter), known(lower[j]) else { continue }
                let candidates = NeuralLM.oneSlips(of: lower[j]).filter(known).sorted()
                guard let fix = model.replacement(for: lower[j], candidates: candidates,
                                                  left: Array(lower[..<j]), next: lower[j + 1]) else { continue }
                if kind == "slip", j == slip {
                    if fix == expected[j].lowercased() { fixed += 1 }
                } else if kind == "slip" {
                    broken += 1
                } else {
                    changed += 1
                }
            }
        }
        XCTAssert((105...113).contains(fixed), "fixed \(fixed) of 300")
        XCTAssertLessThanOrEqual(broken, 5)
        XCTAssertLessThanOrEqual(changed, 10)
    }

    /// The bundled model, or, if the test bundle lacks it, the package in
    /// the source tree compiled here.
    /// Misspelled words, ranked as LatinRanker.corrections does with the
    /// neural model chosen: its P(word | sentence) in place of the n-gram's.
    func testJudgesMisspelledWordsByTheSentence() throws {
        let model = try loadModel()
        let path = Self.root.appendingPathComponent("AkkharaKeyboardExtension/akkhara.sqlite").path
        let dictionary = try XCTUnwrap(AkkharaDictionary(path: path))
        let tree = BKTree()
        dictionary.forEachUnigram(lang: AkkharaDictionary.langEnglish) { word, _, _ in LatinRanker.add(word, to: tree) }
        func correct(_ typed: String, after sentence: String) -> String? {
            let left = NeuralLM.tokens(in: sentence)
            let padded = ["<s>", "<s>"] + left
            let (one, two) = (padded[padded.count - 2], padded[padded.count - 1])
            return LatinRanker.corrections(dictionary: dictionary, tree: tree, misspelling: typed,
                                           lang: AkkharaDictionary.langEnglish, tolerance: 2, maxTypos: 2,
                                           margin: LatinRanker.autocorrectMargin, prevOne: one, prevTwo: two,
                                           isStartSentence: false, specialCases: [:],
                                           fit: { model.probabilities(of: $0, after: left) ?? [:] }).first
        }
        let probabilities = try XCTUnwrap(model.probabilities(of: ["the", "zzzq"], after: ["i", "saw"]))
        XCTAssertNil(probabilities["zzzq"], "unknown words are left to the n-gram")
        XCTAssertGreaterThan(probabilities["the"] ?? 0, 0.01)
        XCTAssertEqual(correct("thr", after: "i went to"), "the")
        XCTAssertEqual(correct("becuase", after: "i stayed home"), "because")
        XCTAssertEqual(correct("wnat", after: "do you"), "want")
        // The model makes try likelier, but test keeps the typed length
        // and is a typo nearer (LatinRanker.sameLengthFirst).
        XCTAssertEqual(correct("tesy", after: "how should i"), "test")
    }

    /// The sentence settles an evenly split roman spelling (neak: អ្នក or
    /// នាក់), and next words skip the model's "<unk>"-like tokens.
    func testKhmerModelReadsTheSentence() throws {
        let model = try loadModel("KhmerWordLSTM", bundled: NeuralLM.khmer)
        let afterHello = try XCTUnwrap(model.probabilities(of: ["អ្នក", "នាក់"], after: ["សួស្ដី"]))
        XCTAssertGreaterThan(afterHello["អ្នក"] ?? 0, afterHello["នាក់"] ?? 0)
        let afterTwoPeople = try XCTUnwrap(model.probabilities(of: ["អ្នក", "នាក់"], after: ["មនុស្ស", "ពីរ"]))
        XCTAssertGreaterThan(afterTwoPeople["នាក់"] ?? 0, afterTwoPeople["អ្នក"] ?? 0)
        let opening = try XCTUnwrap(model.nextWords(after: [], limit: 3))
        XCTAssertEqual(opening.count, 3)
        XCTAssertFalse(opening.contains { $0.hasPrefix("<") }, "\(opening)")
    }

    /// "na" spells ណា and នរណា: the model's reading of the sentence puts the
    /// right one first even with no n-gram context.
    func testSentencePicksBetweenTheWordsNaSpells() throws {
        let model = try loadModel("KhmerWordLSTM", bundled: NeuralLM.khmer)
        // The shipped counts; "rest" stands for every other word, so the two aren't the whole corpus.
        let ranker = RomanRanker(entries: [("na", "ណា"), ("na", "នរណា")],
                                 counts: ["ណា": 11985, "នរណា": 1084, "rest": 5_962_857])
        for (left, expected) in [(["តើ", "នេះ", "ជា"], "នរណា"), (["ខ្ញុំ", "មិន", "ស្គាល់"], "នរណា"),
                                 (["តើ", "អ្នក", "ទៅ"], "ណា"), (["អ្នក", "មក", "ពី"], "ណា")] {
            let ranked = ranker.rank("na", fuzzy: [("na", 0)], prevOne: "<s>", prevTwo: "<s>",
                                     counts: { _, _ in [:] },
                                     fit: { model.probabilities(of: $0, after: left) ?? [:] })
            XCTAssertEqual(ranked.first?.word, expected, "na after \(left)")
        }
    }

    private func loadModel(_ name: String = "EnglishWordLSTM", bundled: NeuralLM? = NeuralLM.bundled) throws -> NeuralLM {
        if let bundled { return bundled }
        let folder = Self.root.appendingPathComponent("AkkharaKit/NeuralLM")
        let compiled = try MLModel.compileModel(at: folder.appendingPathComponent("\(name).mlpackage"))
        return try XCTUnwrap(NeuralLM(model: compiled,
                                      vocabulary: folder.appendingPathComponent("\(name)_vocab.txt")))
    }
}
