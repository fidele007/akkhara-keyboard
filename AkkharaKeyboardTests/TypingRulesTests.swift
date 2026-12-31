import XCTest
@testable import AkkharaKeyboard

final class TypingRulesTests: XCTestCase {

    func testSentencesCapitaliseAtStartAndAfterSentenceEnd() {
        for text in ["", "Hi. ", "Hi!  ", "Why? ", "line\n"] {
            XCTAssertTrue(TypingRules.autoCapitalizes(before: text, type: .sentences), text)
        }
        for text in ["Hi", "Hi ", "Hi.", "e.g", "Hi, "] {
            XCTAssertFalse(TypingRules.autoCapitalizes(before: text, type: .sentences), text)
        }
    }

    func testOtherCapitalisationTypes() {
        XCTAssertTrue(TypingRules.autoCapitalizes(before: "new ", type: .words))
        XCTAssertFalse(TypingRules.autoCapitalizes(before: "new", type: .words))
        XCTAssertFalse(TypingRules.autoCapitalizes(before: "", type: .none))
        XCTAssertTrue(TypingRules.autoCapitalizes(before: "abc", type: .allCharacters))
    }

    func testPeriodShortcutNeedsOneSpaceAfterAWord() {
        XCTAssertTrue(TypingRules.isPeriodShortcut(before: "hello "))
        XCTAssertTrue(TypingRules.isPeriodShortcut(before: "at 5 "))
        XCTAssertTrue(TypingRules.isPeriodShortcut(before: "សួស្តី "))
        XCTAssertTrue(TypingRules.isPeriodShortcut(before: "ឆ្នាំ២០២៦ "))
        XCTAssertFalse(TypingRules.isPeriodShortcut(before: "សួស្តី។ "))
        for text in ["", " ", "hello", "hello. ", "hello  ", "hi, "] {
            XCTAssertFalse(TypingRules.isPeriodShortcut(before: text), text)
        }
    }

    func testSmartPunctuation() {
        func typed(_ key: String, after before: String) -> String? {
            TypingRules.smartPunctuation(key, before: before, quotes: true, dashes: true)
                .map { String(before.dropLast($0.replacing)) + $0.with }
        }
        XCTAssertEqual(typed("\"", after: ""), "“")
        XCTAssertEqual(typed("\"", after: "said “hi"), "said “hi”")
        XCTAssertEqual(typed("'", after: "don"), "don’")
        XCTAssertEqual(typed("'", after: "(“"), "(“‘")
        XCTAssertEqual(typed("-", after: "wait-"), "wait—")
        XCTAssertNil(typed("-", after: "wait"))
        XCTAssertNil(typed("a", after: ""))
        XCTAssertNil(TypingRules.smartPunctuation("'", before: "", quotes: false, dashes: true))
    }

    func testDragDeleteTakesVisibleCharactersWithoutSplittingSequences() {
        for (before, expected) in [("hello", "o"), ("hi. ", " "), ("hi\n", "\n"),
                                   ("កុំ", "កុំ"), ("aé", "é"), ("ae\u{301}", "e\u{301}"),
                                   ("hi👨‍👩‍👧‍👦", "👨‍👩‍👧‍👦"), ("🇰🇭", "🇰🇭"), ("", "")] {
            XCTAssertEqual(TypingRules.dragDeleteChunk(before: before), expected)
        }
    }

    func testDragDeleteByWordTakesTrailingSpacesAndTheWord() {
        for (before, expected) in [("hello world", "world"), ("hello world  ", "world  "), ("hello", "hello"),
                                   ("សួស្តី បង", "បង"), ("  ", "  "), ("", "")] {
            XCTAssertEqual(TypingRules.dragDeleteChunk(before: before, byWord: true), expected)
        }
    }

    func testCursorMoveStepsByWholeCharactersAndClamps() {
        let text = Array("កុំ😀a")  // one Khmer cluster (3 scalars), one emoji (2 units)
        XCTAssertEqual(text.count, 3)
        XCTAssertTrue(TypingRules.cursorMove(in: text, from: 0, steps: 1) == (1, 3))
        XCTAssertTrue(TypingRules.cursorMove(in: text, from: 1, steps: 2) == (3, 3))
        XCTAssertTrue(TypingRules.cursorMove(in: text, from: 3, steps: -2) == (1, -3))
        XCTAssertTrue(TypingRules.cursorMove(in: text, from: 1, steps: -5) == (0, -3))
        XCTAssertTrue(TypingRules.cursorMove(in: text, from: 3, steps: 4) == (3, 0))
    }

    func testEnglishContextNeedsCommonEnglishWords() {
        let counts = ["you": 18168, "do": 6283, "mean": 799, "pizza": 150, "nh": 10]
        let roman: Set = ["mean", "you", "knhom"]
        func english(_ words: [String]) -> Bool {
            TypingRules.isEnglishContext(previous: words, englishCount: { counts[$0] ?? 0 },
                                         isRomanSpelling: roman.contains)
        }
        XCTAssertTrue(english(["do", "you"]))
        XCTAssertTrue(english(["", "You,"]))
        XCTAssertTrue(english(["you", "pizza"]))
        XCTAssertFalse(english(["", ""]))
        XCTAssertFalse(english(["knhom", "you"]))
        XCTAssertFalse(english(["you", "mean"]))
        XCTAssertFalse(english(["you", "nh"]))
        XCTAssertFalse(english(["you", "ខ្ញុំ"]))
    }

    func testRareLatinWordNeedsKnownPhraseAndMatchingEnabledContext() {
        let counts: [LatinLanguage: [Int32: [String: Int]]] = [
            .english: [1: ["lift": 194, "the": 249309, "ban": 64, "tov": 5, "mean": 3144],
                       2: ["the ban": 9]],
            .french: [1: ["le": 105579, "test": 297], 2: ["le test": 20]],
        ]
        let roman: Set = ["ban", "tov", "mean", "knhom"]
        func keeps(_ word: String, after previous: [String],
                   enabled: [LatinLanguage] = [.english, .french]) -> Bool {
            TypingRules.preservesLatinWord(word, previous: previous, enabled: enabled,
                                           count: { counts[$2]?[$1]?[$0] ?? 0 },
                                           isRomanSpelling: roman.contains)
        }
        XCTAssertTrue(keeps("ban", after: ["lift", "the"]))
        XCTAssertTrue(keeps("Ban", after: ["Lift,", "THE"]))
        XCTAssertTrue(keeps("test", after: ["<s>", "le"]))
        XCTAssertTrue(keeps("mean", after: ["<s>", "<s>"]))
        XCTAssertFalse(keeps("ban", after: ["<s>", "<s>"]))
        XCTAssertFalse(keeps("ban", after: ["knhom", "tov"]))
        XCTAssertFalse(keeps("ban", after: ["ខ្ញុំ", "ចង់"]))
        XCTAssertFalse(keeps("mean", after: ["ខ្ញុំ", "អាច"]))
        XCTAssertFalse(keeps("tov", after: ["lift", "the"]))
        XCTAssertFalse(keeps("knhom", after: ["lift", "the"]))
        XCTAssertFalse(keeps("ban", after: ["lift", "the"], enabled: [.french]))
        XCTAssertFalse(keeps("test", after: ["<s>", "le"], enabled: [.english]))
        XCTAssertFalse(keeps("ban", after: ["lift", "the"], enabled: []))
    }

    func testRomanRunIsTheLeftoverWordsAfterTheKhmer() {
        func run(_ text: String) -> [String]? { TypingRules.romanRun(in: text)?.words }
        XCTAssertEqual(run("Tov tais"), ["Tov", "tais"])
        XCTAssertEqual(run("ខ្ញុំneak tov"), ["neak", "tov"])
        XCTAssertEqual(run("ខ្ញុំ neak\u{200B}k'nhom tov"), ["neak", "k'nhom", "tov"])
        XCTAssertEqual(TypingRules.romanRun(in: "ខ្ញុំ Neak  tov")?.span, "Neak  tov")
        XCTAssertEqual(run("a b c d e f")?.count, 6)
        for text in ["", "tov", "ខ្ញុំtov", "neak tov ", "neak, tov", "12 neak tov", "neak tov2", "neak 🙂 tov", "été neak tov", "a b c d e f g"] {
            XCTAssertNil(run(text), text)
        }
    }

    func testNeighboursReadAsLatin() {
        let counts = ["the ban": 3, "you": 5000, "do": 9000, "tov": 10]
        let reads = { TypingRules.readsLatin($0, $1, count: { key, _ in counts[key] ?? 0 }) }
        XCTAssertTrue(reads("the", "ban"))
        XCTAssertTrue(reads("you", "do"))
        XCTAssertFalse(reads("you", "tov"))
    }

    func testShippedCountsPreserveEnglishBanButAllowKhmerContext() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let dictionary = try XCTUnwrap(AkkharaDictionary(path: root.appendingPathComponent(
            "AkkharaKeyboardExtension/akkhara.sqlite").path))
        func keeps(_ word: String, after previous: [String]) -> Bool {
            TypingRules.preservesLatinWord(word, previous: previous, enabled: [.english, .french],
                                           count: { dictionary.counts(for: [$0], gram: $1, lang: $2.dbLang)[$0] ?? 0 },
                                           isRomanSpelling: dictionary.hasRomanSpelling)
        }
        XCTAssertTrue(keeps("ban", after: ["lift", "the"]))
        XCTAssertFalse(keeps("ban", after: ["ខ្ញុំ", "ចង់"]))
        XCTAssertFalse(keeps("tov", after: ["lift", "the"]))
    }

    func testLatinContextNeedsLatinWordsOnly() {
        XCTAssertTrue(TypingRules.isLatinContext(previous: ["knhom", "tov"]))
        XCTAssertTrue(TypingRules.isLatinContext(previous: ["", "Hi,"]))
        XCTAssertTrue(TypingRules.isLatinContext(previous: ["at", "5"]))
        XCTAssertFalse(TypingRules.isLatinContext(previous: ["", ""]))
        XCTAssertFalse(TypingRules.isLatinContext(previous: ["", "5"]))
        XCTAssertFalse(TypingRules.isLatinContext(previous: ["ខ្ញុំ", "tov"]))
        XCTAssertTrue(TypingRules.isLatinContext(previous: ["café", "ok"]))
        // The n-gram sentence-start token is not a Latin word.
        XCTAssertFalse(TypingRules.isLatinContext(previous: ["<s>", "<s>"]))
        XCTAssertTrue(TypingRules.isLatinContext(previous: ["<s>", "Hi"]))
    }

    func testDoubledVowelAddsTheFinalSign() {
        for (vowel, expanded) in [("ា", "ាំ"), ("េ", "េះ"), ("ោ", "ោះ"), ("ែ", "ែះ"), ("ិ", "ិះ"), ("ុ", "ុះ")] {
            let hit = TypingRules.khmerShortcut(vowel, before: "ក" + vowel)
            XCTAssertEqual(hit?.replacing, 1, vowel)
            XCTAssertEqual(hit?.with, expanded, vowel)
        }
        XCTAssertNil(TypingRules.khmerShortcut("ា", before: "ក"))
        XCTAssertNil(TypingRules.khmerShortcut("ី", before: "កី"))   // not a doubling vowel
    }

    func testNyoThenAnusvaraIsKhnhom() {
        XCTAssertEqual(TypingRules.khmerShortcut("ំ", before: "ញ")?.with, "ខ្ញុំ")
        XCTAssertEqual(TypingRules.khmerShortcut("ំ", before: "ទៅញ")?.with, "ខ្ញុំ")
        XCTAssertNil(TypingRules.khmerShortcut("ំ", before: "ក្ញ"))     // a subscript ញ
        XCTAssertNil(TypingRules.khmerShortcut("ំ", before: "ក"))
    }

    func testDoubleDaunPenhBecomesKhanSign() {
        XCTAssertEqual(TypingRules.khmerShortcut("។", before: "ខ្ញុំទៅ។")?.with, "៕")
        XCTAssertNil(TypingRules.khmerShortcut("។", before: "ទៅ"))
    }

    func testDiacriticMarkFollowsTheLetterBeforeTheCursor() {
        for (before, mark) in [("", "៉"), ("ក", "៏"), ("ដ", "៏"), ("ន", "៍"), ("ស", "៊"), ("ហ", "៊"),
                               ("អ", "៊"), ("ម", "៉"), ("ប៉", "៊"), ("ក៏", "៍"), ("ក៍", "៏"), ("ន៍", "៉")] {
            XCTAssertEqual(TypingRules.diacriticMark(before: before), mark, before)
        }
    }

    func testAdaptingTheDiacriticKeyMovesTheOldSubLabelIntoThePopup() {
        let key = Key(label: "់", subLabel: "៉", alternates: ["៊", "ៈ", "៍", "៏"], action: .character("់"))
        let adapted = TypingRules.adaptingDiacritic(key, to: "៏")
        XCTAssertEqual(adapted.subLabel, "៏")
        XCTAssertEqual(KeyAlternates.items(for: adapted), ["៏", "៉", "៊", "ៈ", "៍"])
        // The Khmerism layout's ៉ key: ៊ is already its sub-label, ៏ and ៍ take its place.
        let khmerism = Key(label: "៉", subLabel: "៊", alternates: ["៏", "៍"], action: .character("៉"))
        XCTAssertEqual(TypingRules.adaptingDiacritic(khmerism, to: "៍").subLabel, "៍")
        XCTAssertEqual(KeyAlternates.items(for: TypingRules.adaptingDiacritic(khmerism, to: "៍")), ["៍", "៊", "៏"])
        XCTAssertEqual(TypingRules.adaptingDiacritic(khmerism, to: "៊").subLabel, "៊")
        // Unchanged when the key doesn't offer the mark, or isn't the diacritic key.
        XCTAssertEqual(KeyAlternates.items(for: TypingRules.adaptingDiacritic(key, to: "៌")), KeyAlternates.items(for: key))
        let other = Key(label: "ល", subLabel: "ឡ", alternates: ["៖"], action: .character("ល"))
        XCTAssertEqual(KeyAlternates.items(for: TypingRules.adaptingDiacritic(other, to: "៏")), ["ឡ", "៖"])
    }

    func testRepeatedKhmerWordOffersTheSign() {
        let joined = TypingRules.repeatedKhmerWord(before: "ក្រុមក្រុម", word: "ក្រុម", previous: "ក្រុម")
        XCTAssertEqual(joined?.span, "ក្រុមក្រុម")
        XCTAssertEqual(joined?.suggestion, "ក្រុមៗ")
        XCTAssertEqual(TypingRules.repeatedKhmerWord(before: "ក្រុម ក្រុម", word: "ក្រុម", previous: "ក្រុម")?.span, "ក្រុម ក្រុម")
        XCTAssertNil(TypingRules.repeatedKhmerWord(before: "ក្រុមទៅ", word: "ទៅ", previous: "ក្រុម"))
        XCTAssertNil(TypingRules.repeatedKhmerWord(before: "go go", word: "go", previous: "go"))
        let roman = TypingRules.repeatedKhmerWord(before: "ក្រុម krom", word: "ក្រុម", previous: "ក្រុម", typed: "krom")
        XCTAssertEqual(roman?.span, "ក្រុម krom")
        XCTAssertEqual(roman?.suggestion, "ក្រុមៗ")
    }

    func testDeadKeyMergesIntoLettersThatTakeTheAccent() {
        XCTAssertEqual(TypingRules.deadKeyComposition(accent: "´", letter: "e"), "é")
        XCTAssertEqual(TypingRules.deadKeyComposition(accent: "`", letter: "A"), "À")
        XCTAssertEqual(TypingRules.deadKeyComposition(accent: "^", letter: "o"), "ô")
        XCTAssertEqual(TypingRules.deadKeyComposition(accent: "¨", letter: "i"), "ï")
        XCTAssertNil(TypingRules.deadKeyComposition(accent: "´", letter: "t"))
        XCTAssertNil(TypingRules.deadKeyComposition(accent: "´", letter: " "))
    }

    func testAWordIsKeptForGoodOnItsSecondKeep() {
        var keptOnce: Set<String> = []
        XCTAssertFalse(TypingRules.keepsForGood("whay", keptOnce: &keptOnce))
        XCTAssertTrue(TypingRules.keepsForGood("Whay", keptOnce: &keptOnce))
        XCTAssertTrue(keptOnce.isEmpty)
        XCTAssertFalse(TypingRules.keepsForGood("tesy", keptOnce: &keptOnce), "each word counts its own keeps")
    }

    func testARealWordLearnsItsCorrectionOnTheSecondPickOfTheSameWord() {
        var pickedOnce: [String: String] = [:]
        XCTAssertFalse(TypingRules.learnsRealWordPick("Its", as: "It's", pickedOnce: &pickedOnce))
        XCTAssertTrue(TypingRules.learnsRealWordPick("its", as: "it's", pickedOnce: &pickedOnce))
        XCTAssertTrue(pickedOnce.isEmpty)
        XCTAssertFalse(TypingRules.learnsRealWordPick("form", as: "from", pickedOnce: &pickedOnce))
        XCTAssertFalse(TypingRules.learnsRealWordPick("form", as: "for", pickedOnce: &pickedOnce),
                       "a different pick starts the count again")
        XCTAssertTrue(TypingRules.learnsRealWordPick("form", as: "for", pickedOnce: &pickedOnce))
    }

    func testALearnedPickLosesOnlyTheSentenceCapital() {
        XCTAssertEqual(TypingRules.learnedForm(of: "Test", for: "Tesy"), "test")
        XCTAssertEqual(TypingRules.learnedForm(of: "iOS", for: "Ios"), "iOS")
        XCTAssertEqual(TypingRules.learnedForm(of: "Kobe", for: "kobw"), "Kobe")
        XCTAssertEqual(TypingRules.learnedForm(of: "AN", for: "Any"), "AN", "not aN")
        XCTAssertEqual(TypingRules.learnedForm(of: "USA", for: "Usa"), "USA")
        XCTAssertEqual(TypingRules.learnedForm(of: "TEST", for: "TESY"), "test")
    }

    func testAStoredHalfCapitalIsSpotted() {
        XCTAssertTrue(TypingRules.isHalfCapital("aN"))
        XCTAssertTrue(TypingRules.isHalfCapital("uSA"))
        XCTAssertFalse(TypingRules.isHalfCapital("an"))
        XCTAssertFalse(TypingRules.isHalfCapital("AN"))
        XCTAssertFalse(TypingRules.isHalfCapital("iPhone"))
    }

    func testWhatAPickMayTeach() {
        func applies(_ learned: String, _ typed: String, _ count: Int, _ learnedCount: Int, recases: Bool = false) -> Bool {
            TypingRules.appliesLearned(learned, to: typed, count: count, learnedCount: learnedCount, recases: recases)
        }
        XCTAssertTrue(applies("test", "tesy", 0, 5000), "a misspelling: anything")
        XCTAssertTrue(applies("from", "form", 982, 20_018), "a real word, where the sentence agrees")
        XCTAssertFalse(applies("an", "any", 6385, 16_414), "a common word is never another word")
        // Apostrophe and accent twins, bar ones hardly anyone writes.
        for (learned, typed, count, twin) in [("it's", "its", 4635, 17_097), ("we'll", "well", 9744, 1905),
                                              ("dès", "des", 50_556, 1127), ("compté", "compte", 1594, 44)] {
            XCTAssertTrue(applies(learned, typed, count, twin), learned)
        }
        for (learned, typed, count, twin) in [("U's", "us", 8247, 1), ("a's", "as", 24_742, 11),
                                              ("thank's", "thanks", 1819, 1), ("say's", "says", 1676, 1)] {
            XCTAssertFalse(applies(learned, typed, count, twin), learned)
        }
        // Capitals, unless the dictionary writes them.
        XCTAssertFalse(applies("US", "us", 8247, 8247))
        XCTAssertFalse(applies("Mark", "mark", 503, 503))
        XCTAssertTrue(applies("ID", "id", 181, 181, recases: true))
        XCTAssertTrue(applies("iOS", "ios", 74, 74))
    }

    /// A real word's learned correction applies only where the sentence
    /// calls for it, by the shipped counts.
    func testTheSentenceDecidesARealWordsLearnedCorrection() throws {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AkkharaKeyboardExtension/akkhara.sqlite").path
        let dictionary = try XCTUnwrap(AkkharaDictionary(path: path)), store = PersonalNgrams()
        dictionary.latinPersonal = [AkkharaDictionary.langEnglish: store]
        for _ in 0..<3 {   // the wrong corrections, learned as if typed
            store.learn("from", prevOne: "fill", prevTwo: "the")
            store.learn("it's", prevOne: "one", prevTwo: "of")
        }
        func prefers(_ learned: String, _ typed: String, _ one: String, _ two: String) -> Bool {
            LatinRanker.sentencePrefers(learned, over: typed, prevOne: one, prevTwo: two,
                                        dictionary: dictionary, lang: AkkharaDictionary.langEnglish)
        }
        XCTAssertTrue(prefers("from", "form", "he", "came"))
        XCTAssertFalse(prefers("from", "form", "fill", "the"))
        XCTAssertFalse(prefers("from", "form", "fill", "zzqx"), "no evidence")
        XCTAssertTrue(prefers("it's", "its", "I", "think"))
        XCTAssertFalse(prefers("it's", "its", "one", "of"))
    }

    func testTypingAWordAgainWhereItWasCorrectedIsARetype() {
        XCTAssertTrue(TypingRules.isRetyped("tesy", after: "a ", lastFix: ("a ", "tesy")))
        XCTAssertFalse(TypingRules.isRetyped("tesy", after: "the ", lastFix: ("a ", "tesy")), "elsewhere")
        XCTAssertFalse(TypingRules.isRetyped("tesy", after: "", lastFix: ("", "tesy")), "may be a new message")
        XCTAssertFalse(TypingRules.isRetyped("tesy", after: "a ", lastFix: nil))
    }

    func testAWordPickedTwiceInARowOvertakesACustomMapping() {
        var picks: [String: [String: Int]] = [:]
        func pick(_ khmer: String) { TypingRules.countCustomPick(khmer, for: "na", custom: "នរណា", picks: &picks) }
        pick("ណា")
        XCTAssertNil(TypingRules.customOverride(for: "na", picks: picks))
        pick("ណា")
        XCTAssertEqual(TypingRules.customOverride(for: "na", picks: picks), "ណា")
        pick("នរណា")
        XCTAssertNil(TypingRules.customOverride(for: "na", picks: picks), "picking the mapping takes the lead back")
        pick("ណា")
        pick("ណាស់")
        XCTAssertNil(TypingRules.customOverride(for: "na", picks: picks), "a different word starts again")
    }

    func testKhmerFullStop() {
        XCTAssertTrue(TypingRules.isPeriodShortcut(before: "ខ្ញុំទៅ "), "a word ending in a dependent vowel")
        XCTAssertEqual(TypingRules.periodMark(before: "ខ្ញុំទៅ ", khmerKeyboard: false), "។ ")
        XCTAssertEqual(TypingRules.periodMark(before: "hello ", khmerKeyboard: false), ". ")
        XCTAssertEqual(TypingRules.periodMark(before: "hello ", khmerKeyboard: true), "។ ")
    }
}
