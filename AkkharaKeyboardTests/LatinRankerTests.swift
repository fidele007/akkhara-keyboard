import SQLite3
import XCTest

final class LatinRankerTests: XCTestCase {

    private func typos(_ typed: String, _ word: String) -> Int {
        Levenshtein.typoDistance(Array(typed.unicodeScalars), Array(word.unicodeScalars))
    }

    func testSwappedNeighboursAreOneTypo() {
        XCTAssertEqual(typos("teh", "the"), 1)
        XCTAssertEqual(typos("becuase", "because"), 1)
        XCTAssertEqual(typos("sfill", "still"), 1, "f and t are neighbouring keys")
        XCTAssertEqual(typos("sfill", "will"), 2)
        XCTAssertEqual(typos("still", "still"), 0)
    }

    func testOneTypoBeatsACommonerWordTwoTyposAway() {
        let counts = ["<s>": 1_000_000, "will": 20_000, "still": 4_000]
        let ranked = LatinRanker.rank("sfill", words: ["will", "still"], prevOne: "<s>", prevTwo: "<s>",
                                        counts: counts)
        XCTAssertEqual(ranked.map(\.word), ["still", "will"])
    }

    func testContextIsNormalisedByItsOwnCount() {
        // "still" follows "am" a tenth of the time, which beats "fill"'s
        // higher overall frequency; both are one typo from "sfill".
        let counts = ["<s>": 1_000_000, "am": 1_000, "am still": 100, "still": 4_000, "fill": 50_000]
        let ranked = LatinRanker.rank("sfill", words: ["fill", "still"], prevOne: "i", prevTwo: "am",
                                        counts: counts)
        XCTAssertEqual(ranked.map(\.word), ["still", "fill"])
    }

    func testSameLengthWinsBetweenEquallyCloseWords() {
        // "still" and "fill" are both one typo from "sfill"; "fill" is
        // commoner, but "still" has the typed word's length.
        let counts = ["<s>": 1_000_000, "still": 4_000, "fill": 6_000]
        let ranked = LatinRanker.rank("sfill", words: ["fill", "still"], prevOne: "<s>", prevTwo: "<s>",
                                        counts: counts)
        XCTAssertEqual(ranked.map(\.word), ["still", "fill"])
    }

    func testARareApostropheSpellingLosesToACommonWordOneTypoAway() {
        // The shipped English unigrams hold we'r once: wer is were.
        let counts = ["<s>": 1_000_000, "were": 10_599, "we'r": 1, "don't": 20_000, "done": 9_000]
        XCTAssertEqual(LatinRanker.rank("wer", words: ["we'r", "were"], prevOne: "<s>", prevTwo: "<s>",
                                        counts: counts).first?.word, "were")
        XCTAssertEqual(LatinRanker.rank("dont", words: ["done", "don't"], prevOne: "<s>", prevTwo: "<s>",
                                        counts: counts).first?.word, "don't")
    }

    func testTheTypedWordLeadsWhenItIsAWord() {
        let counts = ["<s>": 1_000_000, "for": 50_000, "form": 1_000]
        let ranked = LatinRanker.rank("form", words: ["for", "form"], prevOne: "<s>", prevTwo: "<s>",
                                        counts: counts)
        XCTAssertEqual(ranked.first?.word, "form")
    }

    // MARK: - Shipped dictionary

    private static let dictionary: AkkharaDictionary? = {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AkkharaKeyboardExtension/akkhara.sqlite").path
        return AkkharaDictionary(path: path)
    }()

    private static let tree: BKTree = {
        let tree = BKTree()
        dictionary?.forEachUnigram(lang: AkkharaDictionary.langEnglish) { word, _, _ in LatinRanker.add(word, to: tree) }
        return tree
    }()

    /// The best correction of `typed` after `prevOne prevTwo`, searched and
    /// ranked as AkkharaCorrector.englishCorrections does.
    private func correct(_ typed: String, _ prevOne: String = "<s>", _ prevTwo: String = "<s>") throws -> String? {
        let dictionary = try XCTUnwrap(Self.dictionary)
        let maxTypos = typed.unicodeScalars.count <= 4 ? 1 : 2
        let words = Array(Set(Self.tree.search(Array(typed.unicodeScalars), tolerance: 2).map(\.word)))
        let counts = dictionary.counts(for: LatinRanker.keys(for: words, prevOne: prevOne, prevTwo: prevTwo),
                                       lang: AkkharaDictionary.langEnglish)
        return LatinRanker.rank(typed, words: words, prevOne: prevOne, prevTwo: prevTwo, counts: counts)
            .first { $0.typos <= maxTypos }?.word
    }

    /// The split of `typed` the shipped bigrams support, as autocorrection finds it.
    private func split(_ typed: String) throws -> String? {
        let dictionary = try XCTUnwrap(Self.dictionary)
        return LatinRanker.bestSplit(of: typed, bigramCounts: dictionary.counts(
            for: LatinRanker.splits(of: typed), gram: 2, lang: AkkharaDictionary.langEnglish))
    }

    func testDayoffsIsDaysOff() {
        XCTAssertEqual(LatinRanker.phrase(for: "dayoffs"), "days off", "not layoffs")
        XCTAssertEqual(LatinRanker.phrase(for: "day offs"), "days off")
        XCTAssertEqual(LatinRanker.phrase(for: "Dayoff"), "Day off")
        XCTAssertNil(LatinRanker.phrase(for: "layoffs"))
    }

    /// U's, in the dictionary once, came right after "us" in the bar.
    func testATwinHardlyAnyoneWritesDoesNotLeadTheBar() throws {
        let dictionary = try XCTUnwrap(Self.dictionary)
        func bar(_ typed: String) -> [String] {
            LatinRanker.corrections(dictionary: dictionary, tree: Self.tree, misspelling: typed,
                                    lang: AkkharaDictionary.langEnglish, tolerance: 2, prevOne: "can", prevTwo: "take",
                                    isStartSentence: false, specialCases: ["u's": "U's"])
        }
        XCTAssertEqual(bar("us").first, "us")
        XCTAssertFalse(bar("us").prefix(4).contains("U's"), "\(bar("us"))")
        XCTAssertFalse(bar("thanks").prefix(2).contains("thank's"), "\(bar("thanks"))")
        XCTAssertTrue(bar("its").prefix(2).contains("it's"), "\(bar("its"))")
        XCTAssertTrue(bar("were").prefix(2).contains("we're"), "\(bar("were"))")
    }

    func testWordsRunTogetherSplit() throws {
        XCTAssertEqual(try split("thisis"), "this is")
        XCTAssertEqual(try split("inthe"), "in the")
        XCTAssertEqual(try split("ofthe"), "of the")
        XCTAssertEqual(try split("alot"), "a lot")
        XCTAssertEqual(try split("iwas"), "i was")
    }

    func testUnigramSplitFindsPairsTheBigramsLack() throws {
        let dictionary = try XCTUnwrap(Self.dictionary)
        func split(_ typed: String) -> String? {
            let halves = Set(LatinRanker.splits(of: typed).flatMap { $0.split(separator: " ").map(String.init) }).sorted()
            return LatinRanker.bestUnigramSplit(of: typed, unigramCounts: dictionary.counts(
                for: halves, gram: 1, lang: AkkharaDictionary.langEnglish))
        }
        XCTAssertEqual(split("understandthat"), "understand that")
        XCTAssertEqual(split("yourwelcome"), "your welcome")
        XCTAssertNil(split("thisis"), "too short")
        XCTAssertNil(split("recieveing"))
    }

    func testWordsBrokenBySpaceJoin() throws {
        let dictionary = try XCTUnwrap(Self.dictionary)
        func join(_ left: String, _ right: String) -> String? {
            LatinRanker.join(left, right, unigramCounts: dictionary.counts(
                for: [left + right], gram: 1, lang: AkkharaDictionary.langEnglish))
        }
        XCTAssertEqual(join("th", "is"), "this")
        XCTAssertEqual(join("beau", "tiful"), "beautiful")
        XCTAssertEqual(join("the", "ir"), "their")
        XCTAssertEqual(join("an", "d"), "and")
        XCTAssertNil(join("the", "cat"))
        XCTAssertNil(join("i", "t"), "too short")
    }

    /// Over the shipped dictionary: common words with a letter beside the
    /// space bar typed as a space come back, and two words meant apart, one
    /// of them slipped (so no longer a word), hardly ever join. A part counts
    /// as a word with 100 uses (SuggestionProvider.wellKnownCount), as the
    /// keyboard only joins when one part isn't one.
    func testSpaceForALetterFillsAndFalsePositives() throws {
        let dictionary = try XCTUnwrap(Self.dictionary)
        let lang = AkkharaDictionary.langEnglish
        var unigrams: [(String, Int)] = []
        dictionary.forEachUnigram(lang: lang) { word, _, count in unigrams.append((word, count)) }
        let count = Dictionary(unigrams, uniquingKeysWith: max)
        let isWord = { (count[$0] ?? 0) >= 100 }
        func fill(_ left: String, _ right: String) -> String? {
            LatinRanker.fill(left, right, unigramCounts: dictionary.counts(
                for: LatinRanker.fills(left, right), gram: 1, lang: lang))
        }
        func join(_ left: String, _ right: String) -> String? {
            LatinRanker.join(left, right, unigramCounts: dictionary.counts(for: [left + right], gram: 1, lang: lang))
        }

        let top = unigrams.prefix(5000).map(\.0).filter { $0.count >= 3 && $0.allSatisfy(\.isLetter) }
        var slips = 0, found = 0, wrong: [String] = []
        for word in top {
            let letters = Array(word)
            for i in 1..<(letters.count - 1) where LatinRanker.spaceNeighbours.contains(letters[i]) {
                let left = String(letters[..<i]), right = String(letters[(i + 1)...])
                guard !isWord(left) || !isWord(right) else { continue }
                slips += 1
                if let filled = fill(left, right) {
                    if filled == word { found += 1 } else { wrong.append("\(left) \(right)→\(filled)") }
                }
            }
        }
        print("fill recall: \(found)/\(slips), wrong word: \(wrong.count)", wrong.prefix(25))

        // Two words meant apart, one slipped (a swap or a dropped letter).
        var pairs = 0, fillFalse: [String] = [], joinFalse: [String] = []
        for first in top.prefix(300) {
            for second in dictionary.nextWords(prevOne: "<s>", prevTwo: first, langs: [lang], limit: 20)
            where second.allSatisfy(\.isLetter) {
                for (index, word) in [first, second].enumerated() {
                    let letters = Array(word)
                    var typos = Set<String>()
                    for i in 0..<letters.count where letters.count > 2 { var d = letters; d.remove(at: i); typos.insert(String(d)) }
                    for i in 0..<(letters.count - 1) { var s = letters; s.swapAt(i, i + 1); typos.insert(String(s)) }
                    for typo in typos where !isWord(typo) {
                        let (left, right) = index == 0 ? (typo, second) : (first, typo)
                        pairs += 1
                        if let filled = fill(left, right) { fillFalse.append("\(left) \(right)→\(filled)") }
                        if let joined = join(left, right) { joinFalse.append("\(left) \(right)→\(joined)") }
                    }
                }
            }
        }
        print("fill false positives: \(fillFalse.count)/\(pairs)", fillFalse.prefix(25))
        print("join false positives: \(joinFalse.count)/\(pairs)", joinFalse.prefix(25))
        XCTAssertGreaterThan(Double(found) / Double(slips), 0.9)
        XCTAssertLessThan(Double(fillFalse.count) / Double(pairs), 0.0005)
        XCTAssertEqual(fill("pro", "lem"), "problem")
        XCTAssertNil(fill("sa", "e"), "same and sane are both common")
    }

    func testMisspelledWordsDoNotSplit() throws {
        for word in ["thier", "becuase", "sfill", "corrext", "teh", "recieve"] {
            XCTAssertNil(try split(word), word)
        }
    }

    /// Over the shipped dictionary: gluing the commonest bigrams recovers
    /// them, and one-slip typos of common words (not words themselves) hardly
    /// ever read as a split.
    func testSplitRecallAndFalsePositives() throws {
        let dictionary = try XCTUnwrap(Self.dictionary)
        var unigrams: [(String, Int)] = []
        dictionary.forEachUnigram(lang: AkkharaDictionary.langEnglish) { word, _, count in unigrams.append((word, count)) }
        let known = Set(unigrams.map(\.0))
        let common = unigrams.sorted { $0.1 > $1.1 }.prefix(5000).map(\.0).filter { $0.count >= 5 && $0.allSatisfy(\.isLetter) }

        var falsePositives: [String] = [], typoCount = 0
        for word in common {
            let l = Array(word)
            for i in 0..<(l.count - 1) {
                var swapped = l; swapped.swapAt(i, i + 1)
                let typo = String(swapped)
                guard !known.contains(typo), typo != word else { continue }
                typoCount += 1
                if try split(typo) != nil { falsePositives.append("\(typo)→\(try split(typo)!)") }
            }
        }
        print("split false positives: \(falsePositives.count)/\(typoCount)", falsePositives.prefix(25))
        XCTAssertLessThan(Double(falsePositives.count) / Double(typoCount), 0.01)

        // Three-letter typos (swaps and dropped letters of short common words).
        let short = unigrams.sorted { $0.1 > $1.1 }.prefix(5000).map(\.0).filter { (3...4).contains($0.count) && $0.allSatisfy(\.isLetter) }
        var shortFalse: [String] = [], shortCount = 0
        for word in short {
            let l = Array(word)
            var typos = Set<String>()
            for i in 0..<l.count { var d = l; d.remove(at: i); typos.insert(String(d)) }
            for i in 0..<(l.count - 1) { var w = l; w.swapAt(i, i + 1); typos.insert(String(w)) }
            for typo in typos where typo.count == 3 && !known.contains(typo) {
                shortCount += 1
                if let found = try split(typo) { shortFalse.append("\(typo)→\(found)") }
            }
        }
        print("3-letter split false positives: \(shortFalse.count)/\(shortCount)", shortFalse.prefix(25))
        XCTAssertLessThan(Double(shortFalse.count) / Double(shortCount), 0.01)
        XCTAssertEqual(try split("iam"), "i am")

        for pair in ["in the", "of the", "to be", "i was", "it is", "you are", "we have", "they were", "going to", "want to",
                     "have been", "do not", "at the", "on the", "for the", "with the", "this is", "that is"] {
            let glued = pair.replacingOccurrences(of: " ", with: "")
            guard glued.count >= 4 else { continue }
            XCTAssertEqual(try split(glued), pair, glued)
        }
    }

    /// A missing space weighs like a typo against a pick the typed text
    /// begins: it keeps the word unless the split's bigram is the commoner
    /// (awar is aware, not a war). Over one-slip typos of the 500 commonest
    /// words of 4+ letters, 7 of 4,966 split, down from 9, and of the 400
    /// commonest bigrams of the 200 commonest words glued, 393 split as before.
    func testASplitWeighsLikeOneTypo() throws {
        XCTAssertFalse(LatinRanker.splitBeats(typed: "awar", splitCount: 87, pick: "aware", pickCount: 300, pickTypos: 1))
        XCTAssertTrue(LatinRanker.splitBeats(typed: "iwas", splitCount: 900, pick: "was", pickCount: 30_000, pickTypos: 1))
        XCTAssertTrue(LatinRanker.splitBeats(typed: "thisis", splitCount: 87, pick: "this", pickCount: 300_000, pickTypos: 2))

        // The measurement takes minutes: TEST_RUNNER_BENCH=1 runs it.
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BENCH"] != nil, "set BENCH to measure over the dictionary")

        let dictionary = try XCTUnwrap(Self.dictionary)
        var unigrams: [String: Int] = [:]
        dictionary.forEachUnigram(lang: AkkharaDictionary.langEnglish) { word, _, count in unigrams[word] = count }
        let byCount = unigrams.sorted { $0.value > $1.value }.map(\.key)
        // (pick, its typos, split, split's bigram count) for `typed`, as autocorrection sees them.
        func decide(_ typed: String) throws -> (old: String?, new: String?) {
            let pick = try correct(typed)
            let pickTypos = pick.map { typos(typed, $0) } ?? .max
            let splits = LatinRanker.splits(of: typed)
            let counts = dictionary.counts(for: splits, gram: 2, lang: AkkharaDictionary.langEnglish)
            guard pickTypos >= 1, let split = LatinRanker.bestSplit(of: typed, bigramCounts: counts) else {
                return (pick, pick)
            }
            let new = LatinRanker.splitBeats(typed: typed, splitCount: counts[split] ?? 0, pick: pick,
                                             pickCount: pick.flatMap { unigrams[$0] } ?? 0, pickTypos: pickTypos)
            return (split, new ? split : pick)
        }

        let keys = "qwertyuiopasdfghjklzxcvbnm"
        var slips = 0, oldSplits: [String] = [], newSplits: [String] = []
        for word in byCount.filter({ $0.count >= 4 && $0.allSatisfy(\.isLetter) }).prefix(500) {
            let l = Array(word)
            var typos: Set<String> = []
            for i in l.indices { var d = l; d.remove(at: i); typos.insert(String(d)) }
            for i in 0..<(l.count - 1) { var s = l; s.swapAt(i, i + 1); typos.insert(String(s)) }
            // One extra and one wrong letter per word, at a fixed spot, to keep it quick.
            let spot = l.count / 2, letter = Array(keys)[word.count % keys.count]
            var extra = l; extra.insert(letter, at: spot); typos.insert(String(extra))
            var wrong = l; wrong[spot] = letter; typos.insert(String(wrong))
            for typo in typos where unigrams[typo] == nil {
                slips += 1
                let (old, new) = try decide(typo)
                if let old, old.contains(" ") { oldSplits.append("\(typo)→\(old)") }
                if let new, new.contains(" ") { newSplits.append("\(typo)→\(new)") }
            }
        }
        print("one-slip typos split: \(oldSplits.count)/\(slips) before, \(newSplits.count) after;",
              "still split:", newSplits.prefix(15))

        let top = byCount.prefix(200)
        let bigrams = top.flatMap { first in top.map { "\(first) \($0)" } }
        let counts = dictionary.counts(for: bigrams, gram: 2, lang: AkkharaDictionary.langEnglish)
        let glued = counts.filter { $0.value >= LatinRanker.minSplitCount }.sorted { $0.value > $1.value }
            .map(\.key).filter { unigrams[$0.replacingOccurrences(of: " ", with: "")] == nil }.prefix(400)
        var oldFound = 0, newFound = 0, lost: [String] = []
        for pair in glued {
            let (old, new) = try decide(pair.replacingOccurrences(of: " ", with: ""))
            if old == pair { oldFound += 1 }
            if new == pair { newFound += 1 } else if old == pair { lost.append("\(pair)→\(new ?? "-")") }
        }
        print("glued bigrams split: \(oldFound)/\(glued.count) before, \(newFound) after; lost:", lost.prefix(15))
        XCTAssertLessThan(newSplits.count, oldSplits.count)
        XCTAssertGreaterThanOrEqual(Double(newFound), Double(oldFound) * 0.98)
    }

    func testCommonTyposOverTheShippedDictionary() throws {
        XCTAssertEqual(try correct("sfill"), "still")
        XCTAssertEqual(try correct("sfill", "<s>", "i"), "still")
        XCTAssertEqual(try correct("sfill", "i", "am"), "still")
        XCTAssertEqual(try correct("corrext", "<s>", "auto-"), "correct")
        XCTAssertEqual(try correct("teh"), "the")
        XCTAssertEqual(try correct("thsi"), "this")
        XCTAssertEqual(try correct("becuase"), "because")
        XCTAssertEqual(try correct("tbjnk", "<s>", "you"), "think")
        XCTAssertEqual(try correct("wirk", "to", "go"), "work")
    }

    func testAnUnfinishedWordBeatsACommonWordTwoTyposAway() {
        // implem is two typos from simple, but only the start of implement.
        let counts = ["<s>": 1_000_000, "simple": 500, "implement": 10]
        let ranked = LatinRanker.rank("implem", words: ["simple", "implement"], prevOne: "<s>", prevTwo: "<s>",
                                        counts: counts)
        XCTAssertEqual(ranked.map(\.word), ["implement", "simple"])
        XCTAssertEqual(ranked.first?.typos, 0)
    }

    // MARK: - Taps

    /// QWERTY key centres in key widths, rows 1.37 widths apart.
    private static let qwerty: [Unicode.Scalar: CGPoint] = {
        var centres: [Unicode.Scalar: CGPoint] = [:]
        for (row, (keys, offset)) in [("qwertyuiop", 0.0), ("asdfghjkl", 0.5), ("zxcvbnm", 1.5)].enumerated() {
            for (i, key) in keys.unicodeScalars.enumerated() {
                centres[key] = CGPoint(x: offset + Double(i) + 0.5, y: Double(row) * 1.37)
            }
        }
        return centres
    }()

    /// Taps for `typed`: on each key's centre, but `offsets` moved by (dx, dy).
    private func taps(_ typed: String, _ offsets: [Int: CGVector] = [:]) -> LatinRanker.Taps {
        let points = typed.unicodeScalars.enumerated().map { i, key in
            Self.qwerty[key].map { CGPoint(x: $0.x + (offsets[i]?.dx ?? 0), y: $0.y + (offsets[i]?.dy ?? 0)) } ?? .zero
        }
        return LatinRanker.Taps(points: points, centres: Self.qwerty, pitch: 1)
    }

    func testATapOnTheEdgeOfAKeyMakesItsNeighbourLikely() {
        let typed = Array("tesy".unicodeScalars), test = Array("test".unicodeScalars)
        // y tapped on its edge next to t: as likely as not meant for t.
        let edge = LatinRanker.tapChannel(typed: typed, word: test, taps: taps("tesy", [3: CGVector(dx: -0.45, dy: 0)]))
        // y tapped dead centre: aimed at the wrong key, the flat one-typo weight.
        let centre = LatinRanker.tapChannel(typed: typed, word: test, taps: taps("tesy"))
        XCTAssertGreaterThan(edge, 0.5)
        XCTAssertEqual(centre, LatinRanker.weightPerTypo, accuracy: 1e-9)
        // Other slips cost the flat weight: a dropped letter.
        XCTAssertEqual(LatinRanker.tapChannel(typed: Array("tst".unicodeScalars), word: test, taps: taps("tst")),
                       LatinRanker.weightPerTypo, accuracy: 1e-9)
    }

    func testTesyIsCorrectedToTestWithOrWithoutTaps() throws {
        let dictionary = try XCTUnwrap(Self.dictionary)
        func correct(_ taps: LatinRanker.Taps?) -> String? {
            LatinRanker.corrections(dictionary: dictionary, tree: Self.tree, misspelling: "tesy",
                                    lang: AkkharaDictionary.langEnglish, tolerance: 2, maxTypos: 2,
                                    margin: LatinRanker.autocorrectMargin, prevOne: "should", prevTwo: "i",
                                    isStartSentence: false, specialCases: [:], taps: taps).first
        }
        // A word no language knows goes to its best candidate, even one only
        // just ahead (test over they): the bar's first slot keeps it as typed.
        XCTAssertEqual(correct(nil), "test")
        XCTAssertEqual(correct(taps("tesy")), "test")
        XCTAssertEqual(correct(taps("tesy", [3: CGVector(dx: -0.4, dy: 0)])), "test")
    }

    /// A word of the typed length goes first only when it's fewer typos
    /// away than the top pick: tesy is test over try, but tst stays test,
    /// not the same-length tat at as many typos.
    func testSameLengthWordsFewerTyposAwayGoFirst() {
        typealias C = LatinRanker.Candidate
        let tesy = LatinRanker.sameLengthFirst([C(word: "try", score: 1e-6, typos: 2), C(word: "test", score: 8e-7, typos: 1)],
                                               typedLength: 4)
        XCTAssertEqual(tesy.map(\.word), ["test", "try"])
        let tst = [C(word: "test", score: 1e-5, typos: 1), C(word: "tat", score: 1e-6, typos: 1)]
        XCTAssertEqual(LatinRanker.sameLengthFirst(tst, typedLength: 3).map(\.word), ["test", "tat"])
        // A top pick that keeps the length stays first: thq is the (two
        // typos, q and e aren't neighbours), not tha (one).
        let thq = [C(word: "the", score: 1e-2, typos: 2), C(word: "tha", score: 1e-5, typos: 1)]
        XCTAssertEqual(LatinRanker.sameLengthFirst(thq, typedLength: 3).map(\.word), ["the", "tha"])
    }

    func testImplementIsOfferedForImplem() throws {
        let dictionary = try XCTUnwrap(Self.dictionary)
        let words = LatinRanker.corrections(dictionary: dictionary, tree: Self.tree, misspelling: "implem",
                                            lang: AkkharaDictionary.langEnglish, tolerance: 3,
                                            prevOne: "we", prevTwo: "already", isStartSentence: false,
                                            specialCases: [:])
        XCTAssertEqual(words.first, "implement")
    }

    /// An app update replaces the database file under a running keyboard.
    /// SQLite used to give up on the open file, every count came back empty
    /// and the corrections were the system checker's (younge → lounge, not
    /// younger). Opened immutable, the connection keeps reading the file it
    /// opened, the one the correction trees were built from.
    func testCountsSurviveTheDatabaseFileBeingReplaced() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("replaced-\(UUID()).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        func write(_ count: Int) {
            var db: OpaquePointer?
            XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
            sqlite3_exec(db, """
                CREATE TABLE ngram (keyword TEXT, count INTEGER, gram INTEGER, lang INTEGER, other TEXT);
                INSERT INTO ngram VALUES ('younger', \(count), 1, 1, '');
                """, nil, nil, nil)
            sqlite3_close(db)
        }
        write(5)
        let dictionary = try XCTUnwrap(AkkharaDictionary(path: url.path))
        XCTAssertEqual(dictionary.counts(for: ["younger"], lang: AkkharaDictionary.langEnglish), ["younger": 5])
        try FileManager.default.removeItem(at: url)
        write(7)
        XCTAssertEqual(dictionary.counts(for: ["younger"], lang: AkkharaDictionary.langEnglish), ["younger": 5])
        XCTAssertEqual(dictionary.counts(for: ["younger"], gram: 1, lang: AkkharaDictionary.langEnglish), ["younger": 5])
        let reopened = try XCTUnwrap(AkkharaDictionary(path: url.path))
        XCTAssertEqual(reopened.counts(for: ["younger"], lang: AkkharaDictionary.langEnglish), ["younger": 7])
    }
}
