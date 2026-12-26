import XCTest

final class PersonalNgramsTests: XCTestCase {

    func testLearnCountsTheWordAndItsContext() {
        let store = PersonalNgrams()
        store.learn("ទៅ", prevOne: "<s>", prevTwo: "ខ្ញុំ")
        store.learn("ទៅ", prevOne: "<s>", prevTwo: "ខ្ញុំ")
        XCTAssertEqual(store.counts(for: ["ទៅ", "ខ្ញុំ ទៅ", "<s> ខ្ញុំ ទៅ", "ផ្សារ"]),
                       ["ទៅ": 2, "ខ្ញុំ ទៅ": 2, "<s> ខ្ញុំ ទៅ": 2])
    }

    func testMissingContextLearnsOnlyWhatIsKnown() {
        let store = PersonalNgrams()
        store.learn("ទៅ", prevOne: "", prevTwo: "")
        store.learn("ផ្សារ", prevOne: "", prevTwo: "ទៅ")
        XCTAssertEqual(store.counts(for: ["ទៅ", "ផ្សារ", "ទៅ ផ្សារ"]), ["ទៅ": 1, "ផ្សារ": 1, "ទៅ ផ្សារ": 1])
    }

    func testCompletionsAndContinuations() {
        let store = PersonalNgrams()
        store.learn("សួស្ដី", prevOne: "<s>", prevTwo: "<s>")
        store.learn("សួរ", prevOne: "<s>", prevTwo: "<s>")
        XCTAssertEqual(Set(store.completions(prefix: "សួ").map(\.word)), ["សួស្ដី", "សួរ"])
        XCTAssertEqual(store.completions(prefix: "សួរ").map(\.word), [], "the prefix itself isn't a completion")
        XCTAssertEqual(Set(store.continuations(of: "<s>").map(\.word)), ["សួស្ដី", "សួរ"])
        XCTAssertEqual(Set(store.continuations(of: "<s> <s>").map(\.word)), ["សួស្ដី", "សួរ"])
    }

    func testWordCountsAndRemoveDropEveryNgramMentioningTheWord() {
        let store = PersonalNgrams()
        store.learn("ទៅ", prevOne: "<s>", prevTwo: "ខ្ញុំ")
        store.learn("ផ្សារ", prevOne: "ខ្ញុំ", prevTwo: "ទៅ")
        XCTAssertEqual(store.wordCounts(), ["ទៅ": 1, "ផ្សារ": 1], "n-grams aren't words")
        store.remove(["ទៅ"])
        XCTAssertEqual(store.wordCounts(), ["ផ្សារ": 1])
        XCTAssertEqual(store.counts(for: ["ខ្ញុំ ទៅ", "<s> ខ្ញុំ ទៅ", "ទៅ ផ្សារ", "ខ្ញុំ ទៅ ផ្សារ"]), [:],
                       "the removed word can't come back through its context")
    }

    func testRoundTripsThroughData() throws {
        let store = PersonalNgrams()
        store.learn("ទៅ", prevOne: "<s>", prevTwo: "ខ្ញុំ")
        let restored = try XCTUnwrap(PersonalNgrams(data: XCTUnwrap(store.data())))
        XCTAssertEqual(restored.counts(for: ["ទៅ", "ខ្ញុំ ទៅ"]), ["ទៅ": 1, "ខ្ញុំ ទៅ": 1])
        XCTAssertNil(PersonalNgrams(data: Data("not json".utf8)))
    }

    func testPruningKeepsTheMostUsed() {
        var counts: [String: Int] = [:]
        for i in 0..<PersonalNgrams.maxEntries { counts["w\(i)"] = 1 }
        let store = PersonalNgrams(counts: counts)
        store.learn("ទៅ", prevOne: "", prevTwo: "")
        store.learn("ទៅ", prevOne: "", prevTwo: "")
        XCTAssertEqual(store.counts(for: ["ទៅ"]), ["ទៅ": 2])
        XCTAssertLessThanOrEqual(store.counts(for: counts.keys.sorted()).count, PersonalNgrams.maxEntries / 2)
    }

    // MARK: - Blending into the dictionary

    func testBlendPutsAWordUsedThreeTimesFirst() {
        let dictionary = [("បាន", 1000), ("ជា", 800), ("មាន", 600)].map { (word: $0.0, count: $0.1) }
        XCTAssertEqual(AkkharaDictionary.blend(dictionary, learned: [], limit: 3), ["បាន", "ជា", "មាន"])
        XCTAssertEqual(AkkharaDictionary.blend(dictionary, learned: [(word: "មាន", count: 1)], limit: 3),
                       ["មាន", "បាន", "ជា"], "600 + 500 beats 1000")
        XCTAssertEqual(AkkharaDictionary.blend(dictionary, learned: [(word: "ខ្ញុំ", count: 3)], limit: 1),
                       ["ខ្ញុំ"], "a word the dictionary lacks still ranks")
    }

    func testLearnedWordsReachTheRealDictionary() throws {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AkkharaKeyboardExtension/akkhara.sqlite").path
        let dictionary = try XCTUnwrap(AkkharaDictionary(path: path))
        let khmer = AkkharaDictionary.langKhmer
        XCTAssertFalse(dictionary.nextWords(prevOne: "<s>", prevTwo: "<s>", langs: [khmer], limit: 3).contains("ខ្ញុំ"))

        let shipped = dictionary.counts(for: ["<s> ខ្ញុំ"], gram: 2, lang: khmer)["<s> ខ្ញុំ"] ?? 0
        let store = PersonalNgrams()
        dictionary.personal = store
        for _ in 0..<3 { store.learn("ខ្ញុំ", prevOne: "<s>", prevTwo: "<s>") }
        XCTAssertEqual(dictionary.nextWords(prevOne: "<s>", prevTwo: "<s>", langs: [khmer], limit: 3).first, "ខ្ញុំ")
        XCTAssertEqual(dictionary.completions(prefix: "ខ្ញ", lang: khmer, limit: 3).first, "ខ្ញុំ")
        XCTAssertEqual(dictionary.counts(for: ["<s> ខ្ញុំ"], gram: 2, lang: khmer)["<s> ខ្ញុំ"],
                       shipped + 3 * AkkharaDictionary.learnedWeight[2]!)
        XCTAssertNil(dictionary.counts(for: ["ខ្ញុំ"], lang: AkkharaDictionary.langEnglish)["ខ្ញុំ"],
                     "English lookups are untouched")

        store.learn("zzqx", prevOne: "", prevTwo: "")
        XCTAssertEqual(dictionary.shipped(["ខ្ញុំ", "the", "zzqx"]), ["ខ្ញុំ", "the"])
    }

    /// English learns like Khmer, in its own store: learned pairs lead the
    /// predictions and completions, a learned word becomes a correction
    /// candidate the dictionary lacks, and other languages are untouched.
    func testLatinLearningAdaptsEnglishOnly() throws {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AkkharaKeyboardExtension/akkhara.sqlite").path
        let dictionary = try XCTUnwrap(AkkharaDictionary(path: path))
        let english = AkkharaDictionary.langEnglish, french = AkkharaDictionary.langFrench
        XCTAssertNotEqual(dictionary.nextWords(prevOne: "<s>", prevTwo: "akkhara", langs: [english], limit: 3).first,
                          "keyboard")

        let store = PersonalNgrams()
        dictionary.latinPersonal = [english: store]
        for _ in 0..<2 {
            store.learn("akkhara", prevOne: "<s>", prevTwo: "<s>")
            store.learn("keyboard", prevOne: "<s>", prevTwo: "akkhara")
            store.learn("sokha", prevOne: "i", prevTwo: "love")
        }
        XCTAssertEqual(dictionary.nextWords(prevOne: "<s>", prevTwo: "akkhara", langs: [english], limit: 3).first,
                       "keyboard")
        XCTAssertEqual(dictionary.completions(prefix: "akk", lang: english, limit: 3).first, "akkhara")
        XCTAssertEqual(dictionary.counts(for: ["sokha"], gram: 1, lang: english)["sokha"],
                       2 * AkkharaDictionary.latinLearnedWeight[1]!)
        XCTAssertNil(dictionary.counts(for: ["sokha"], gram: 1, lang: french)["sokha"], "French is untouched")

        let tree = BKTree()
        dictionary.forEachUnigram(lang: english) { word, _, _ in LatinRanker.add(word, to: tree) }
        let fixes = LatinRanker.corrections(dictionary: dictionary, tree: tree, misspelling: "sokhs", lang: english,
                                            tolerance: 2, maxTypos: 2, margin: LatinRanker.autocorrectMargin,
                                            prevOne: "i", prevTwo: "love", isStartSentence: false, specialCases: [:])
        XCTAssertEqual(fixes.first, "sokha")
    }

    /// What the user typed (or was wrongly corrected to) defends a word but
    /// is no evidence against another: one "thank's" mustn't turn every
    /// later "thanks" there into it.
    func testLearnedUsesNeverReplaceARealWord() throws {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AkkharaKeyboardExtension/akkhara.sqlite").path
        let dictionary = try XCTUnwrap(AkkharaDictionary(path: path))
        let english = AkkharaDictionary.langEnglish, store = PersonalNgrams()
        dictionary.latinPersonal = [english: store]
        let tree = BKTree()
        dictionary.forEachUnigram(lang: english) { word, _, _ in LatinRanker.add(word, to: tree) }
        func fix(_ word: String, _ one: String, _ two: String) -> String? {
            CorrectionRanker.realWordCorrection(dictionary: dictionary, tree: tree, word: word, prevOne: one,
                                                prevTwo: two, specialCases: [:])
        }
        for _ in 0..<3 {
            store.learn("thank's", prevOne: "send", prevTwo: "my")
            store.learn("noon", prevOne: "about", prevTwo: "the")
        }
        XCTAssertNil(fix("thanks", "send", "my"))
        XCTAssertNil(fix("moon", "about", "the"))
        XCTAssertEqual(fix("wang", "do", "you"), "want", "the shipped counts still correct")
    }

    /// The user's own counts take a share of a model's probabilities: a
    /// word they write after this one gains, the rest lose a little.
    func testAdaptedMixesTheUsersHabitsIn() {
        let store = PersonalNgrams()
        XCTAssertEqual(store.adapted(["test": 0.2, "try": 0.8], prevTwo: "i"), ["test": 0.2, "try": 0.8],
                       "nothing learned: unchanged")
        for _ in 0..<4 { store.learn("test", prevOne: "should", prevTwo: "i") }
        let mixed = store.adapted(["test": 0.2, "try": 0.8], prevTwo: "i")
        let w = PersonalNgrams.adaptationWeight
        XCTAssertEqual(mixed["test"]!, (1 - w) * 0.2 + w * 1, accuracy: 1e-9)
        XCTAssertEqual(mixed["try"]!, (1 - w) * 0.8, accuracy: 1e-9)
    }

    func testExactRomanSpellingLookup() throws {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AkkharaKeyboardExtension/akkhara.sqlite").path
        let dictionary = try XCTUnwrap(AkkharaDictionary(path: path))
        for roman in ["kak", "kok", "kokomok"] {
            XCTAssertTrue(dictionary.hasRomanSpelling(roman), roman)
        }
        for word in ["kokom", "kakx", "tbjnk", ""] {
            XCTAssertFalse(dictionary.hasRomanSpelling(word), word)
        }
    }

    /// Every edit changes the version, so a ranking cached on it is redone.
    func testVersionChangesWithEveryEdit() {
        let store = PersonalNgrams()
        var seen = [store.version]
        store.learn("ទៅ", prevOne: "<s>", prevTwo: "ខ្ញុំ")
        seen.append(store.version)
        store.remove(["ទៅ"])
        seen.append(store.version)
        store.removeAll()
        seen.append(store.version)
        XCTAssertEqual(Set(seen).count, seen.count, "\(seen)")
    }
}
