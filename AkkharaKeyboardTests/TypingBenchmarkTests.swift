import XCTest

/// How many gestures typing real Khmer takes, with and without the
/// suggestion bar — the number every typing-speed change is judged by.
///
/// The text (TypingBenchmarkText.txt) is replayed word by word on the NiDA
/// layout. Before each gesture the simulated user looks at the bar and taps
/// the word as soon as it appears in the first `visibleSlots` candidates.
/// The bar is modelled as an ideal one: next-word predictions at the start of
/// a word, the dictionary's prefix completions after that. The real bar
/// interleaves fuzzy corrections into those slots, so this is the ceiling the
/// real bar is working toward rather than a measurement of it.
///
/// Gesture costs: a tap or a flick is 1 (flick reaches the SHIFT character),
/// a hold-popup alternate is 2 (the hold is about as slow as a second tap).
final class TypingBenchmarkTests: XCTestCase {

    struct Options {
        var visibleSlots = 3
        /// Offer next-word predictions at the start of a sentence too.
        var predictAtSentenceStart = false
        /// A consonant's subscript (្ + consonant) is one downward flick.
        var subscriptFlick = false
        /// Learn each word as it's typed (PersonalNgrams), like the keyboard.
        var learn = false
        /// Learn the whole text once before measuring: a returning user.
        var learnedBefore = false
        /// Rank prefix completions by the preceding words, not frequency alone.
        var contextCompletions = false
    }

    struct Result {
        var gestures = 0
        var gesturesWithoutBar = 0
        var scalars = 0
        var savings: Double { 1 - Double(gestures) / Double(gesturesWithoutBar) }
        var gesturesPerScalar: Double { Double(gestures) / Double(scalars) }
    }

    // MARK: - Benchmark

    func testKeystrokeSavings() throws {
        let dictionary = try openDictionary()
        let sentences = try benchmarkSentences()

        let baseline = run(sentences, dictionary: dictionary, options: Options())
        report("baseline", baseline)
        let sentenceStart = run(sentences, dictionary: dictionary,
                                options: Options(predictAtSentenceStart: true))
        report("+ sentence-start predictions", sentenceStart)
        let subscripts = run(sentences, dictionary: dictionary,
                             options: Options(predictAtSentenceStart: true, subscriptFlick: true))
        report("+ subscript flick", subscripts)
        let learning = run(sentences, dictionary: dictionary,
                           options: Options(predictAtSentenceStart: true, subscriptFlick: true, learn: true))
        report("+ learning as you type", learning)
        let returning = run(sentences, dictionary: dictionary,
                            options: Options(predictAtSentenceStart: true, subscriptFlick: true,
                                             learn: true, learnedBefore: true))
        report("returning user (text learned before)", returning)
        let learningNoOpeners = run(sentences, dictionary: dictionary,
                                    options: Options(subscriptFlick: true, learn: true))
        report("learning, no sentence-start predictions", learningNoOpeners)
        let all = Options(predictAtSentenceStart: true, subscriptFlick: true, learn: true,
                          contextCompletions: true)
        let context = run(sentences, dictionary: dictionary, options: all)
        report("+ context-ranked completions", context)
        var returningAll = all
        returningAll.learnedBefore = true
        report("returning user, everything", run(sentences, dictionary: dictionary, options: returningAll))

        // The real bar gives completions about two of its three visible slots
        // while a word is being typed (the third is a correction).
        var twoSlots = Options(predictAtSentenceStart: true, subscriptFlick: true, learn: true)
        twoSlots.visibleSlots = 2
        let twoBefore = run(sentences, dictionary: dictionary, options: twoSlots)
        report("2 slots, frequency-ranked completions", twoBefore)
        twoSlots.contextCompletions = true
        let twoAfter = run(sentences, dictionary: dictionary, options: twoSlots)
        report("2 slots, context-ranked completions", twoAfter)

        // Regression floors: measured 2026-09-26, rounded down.
        XCTAssertGreaterThan(baseline.savings, 0.30)
        // The dictionary's sentence openers come from news text, whose
        // "sentences" start at clause breaks (និង, ដែល, ដោយ), so on their own
        // they don't help everyday text; learned openers do (see below).
        XCTAssertLessThanOrEqual(sentenceStart.gestures, baseline.gestures)
        XCTAssertLessThan(subscripts.gestures, sentenceStart.gestures)
        XCTAssertLessThan(learning.gestures, subscripts.gestures)
        XCTAssertLessThan(returning.gestures, learning.gestures)
        XCTAssertLessThan(learning.gestures, learningNoOpeners.gestures, "learned openers pay off")
        XCTAssertLessThan(context.gestures, learning.gestures)
        XCTAssertLessThan(twoAfter.gestures, twoBefore.gestures)
    }

    func run(_ sentences: [[String]], dictionary: AkkharaDictionary, options: Options) -> Result {
        let costs = Self.gestureCosts(subscriptFlick: options.subscriptFlick)
        let personal = PersonalNgrams()
        dictionary.personal = options.learn ? personal : nil
        defer { dictionary.personal = nil }
        func learn(_ sentence: [String], _ index: Int) {
            personal.learn(sentence[index], prevOne: index >= 2 ? sentence[index - 2] : "<s>",
                           prevTwo: index >= 1 ? sentence[index - 1] : "<s>")
        }
        if options.learnedBefore {
            for sentence in sentences { sentence.indices.forEach { learn(sentence, $0) } }
        }
        var result = Result()
        for sentence in sentences {
            for (index, word) in sentence.enumerated() {
                let prevTwo = index >= 1 ? sentence[index - 1] : "<s>"
                let prevOne = index >= 2 ? sentence[index - 2] : "<s>"
                let steps = Self.gestures(for: word, costs: costs)
                let typed = steps.reduce(0) { $0 + $1.cost }
                result.gesturesWithoutBar += typed
                result.scalars += word.unicodeScalars.count

                var spent = 0
                var prefix = ""
                var done = false
                for step in steps {
                    let shown: [String]
                    if prefix.isEmpty {
                        let atStart = prevTwo == "<s>"
                        shown = atStart && !options.predictAtSentenceStart ? []
                            : dictionary.nextWords(prevOne: prevOne, prevTwo: prevTwo,
                                                   langs: [AkkharaDictionary.langKhmer],
                                                   limit: options.visibleSlots)
                    } else {
                        shown = options.contextCompletions
                            ? dictionary.completions(prefix: prefix, prevOne: prevOne, prevTwo: prevTwo,
                                                     lang: AkkharaDictionary.langKhmer,
                                                     limit: Int32(options.visibleSlots))
                            : dictionary.completions(prefix: prefix, lang: AkkharaDictionary.langKhmer,
                                                     limit: Int32(options.visibleSlots))
                    }
                    if shown.prefix(options.visibleSlots).contains(word) {
                        spent += 1
                        done = true
                        break
                    }
                    spent += step.cost
                    prefix += step.text
                }
                result.gestures += done ? spent : typed
                if options.learn { learn(sentence, index) }
            }
        }
        return result
    }

    // MARK: - Gesture model

    /// Gestures per typable string on NiDA: tap = 1, flick (SHIFT char or,
    /// with `subscriptFlick`, a consonant's subscript) = 1, hold-popup
    /// alternate = 2.
    static func gestureCosts(subscriptFlick: Bool = false) -> [String: Int] {
        var costs: [String: Int] = [:]
        func add(_ text: String, _ cost: Int) { costs[text] = min(costs[text] ?? .max, cost) }
        for row in KhmerLayout.nida.rows {
            for key in row {
                add(key.label, 1)
                if let shift = key.shift { add(shift, 1) }
                for alternate in key.alternates ?? [] { add(alternate, 2) }
                if subscriptFlick, let coeng = Key.subscriptForm(of: key.label) {
                    add(coeng, 1)
                }
            }
        }
        return costs
    }

    /// Greedy longest-match split of `word` into typable strings.
    static func gestures(for word: String, costs: [String: Int]) -> [(text: String, cost: Int)] {
        let scalars = Array(word.unicodeScalars)
        let longest = costs.keys.map(\.unicodeScalars.count).max() ?? 1
        var steps: [(String, Int)] = []
        var i = 0
        while i < scalars.count {
            var matched = false
            for length in stride(from: min(longest, scalars.count - i), through: 1, by: -1) {
                let text = String(String.UnicodeScalarView(scalars[i..<i + length]))
                if let cost = costs[text] {
                    steps.append((text, cost))
                    i += length
                    matched = true
                    break
                }
            }
            if !matched {
                XCTFail("No key types \(scalars[i]) in \(word)")
                steps.append((String(scalars[i]), 1))
                i += 1
            }
        }
        return steps
    }

    func testGestureModel() {
        let plain = Self.gestureCosts()
        // ក ្ រ ុ ង: five taps; ុ is a tap, ង a tap.
        XCTAssertEqual(Self.gestures(for: "ក្រុង", costs: plain).map(\.cost), [1, 1, 1, 1, 1])
        // ាំ is ា's SHIFT character: one flick, not two taps.
        XCTAssertEqual(Self.gestures(for: "ាំ", costs: plain).map(\.text), ["ាំ"])
        let flick = Self.gestureCosts(subscriptFlick: true)
        XCTAssertEqual(Self.gestures(for: "ក្រុង", costs: flick).map(\.text), ["ក", "្រ", "ុ", "ង"])
    }

    // MARK: - Fixtures

    private func report(_ name: String, _ result: Result) {
        print(String(format: "TypingBenchmark %@: %d gestures (%d without bar) for %d scalars — %.1f%% saved, %.3f gestures/scalar",
                     name, result.gestures, result.gesturesWithoutBar, result.scalars,
                     result.savings * 100, result.gesturesPerScalar))
    }

    private var sourceRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    func openDictionary() throws -> AkkharaDictionary {
        let path = sourceRoot.appendingPathComponent("AkkharaKeyboardExtension/akkhara.sqlite").path
        return try XCTUnwrap(AkkharaDictionary(path: path), "akkhara.sqlite not readable at \(path)")
    }

    func benchmarkSentences() throws -> [[String]] {
        let url = sourceRoot.appendingPathComponent("AkkharaKeyboardTests/TypingBenchmarkText.txt")
        return try String(contentsOf: url, encoding: .utf8)
            .split(separator: "\n")
            .filter { !$0.hasPrefix("#") }
            .map { $0.split(separator: " ").map(String.init) }
    }
}
