import XCTest

final class LatinLanguageTests: XCTestCase {

    func testFoldDropsAccentsAndCase() {
        XCTAssertEqual(LatinText.fold("Était"), "etait")
        XCTAssertEqual(LatinText.fold("ça"), "ca")
        XCTAssertEqual(LatinText.fold("peut-être"), "peut-etre")
        XCTAssertNotEqual(LatinText.fold("the"), LatinText.fold("thé").appending("x"))
    }

    func testElisions() {
        XCTAssertTrue(LatinText.isElision("l'"))
        XCTAssertTrue(LatinText.isElision("Qu’"))
        XCTAssertTrue(LatinText.isElision("jusqu'"))
        XCTAssertFalse(LatinText.isElision("aujourd'"))
        XCTAssertFalse(LatinText.isElision("l"))
    }

    func testContextWordsSplitElisionsLikeTheData() {
        XCTAssertEqual(LatinText.contextWords(["je", "l’homme"]), ["je", "l'", "homme"])
        XCTAssertEqual(LatinText.contextWords(["qu'il", "aujourd'hui", "don’t", "l'"]),
                       ["qu'", "il", "aujourd'hui", "don't", "l'"])
    }

    func testLatinWords() {
        XCTAssertTrue(LatinText.isLatinWord("être"))
        XCTAssertTrue(LatinText.isLatinWord("l'"))
        XCTAssertTrue(LatinText.isLatinWord("peut-être"))
        XCTAssertFalse(LatinText.isLatinWord("ខ្ញុំ"))
        XCTAssertFalse(LatinText.isLatinWord("5"))
        XCTAssertFalse(LatinText.isLatinWord("'"))
    }

    func testOrderedPutsTheSentenceLanguageFirst() {
        XCTAssertEqual(LatinLanguage.ordered([.english, .french], leading: .french), [.french, .english])
        XCTAssertEqual(LatinLanguage.ordered([.english, .french], leading: nil), [.english, .french])
        XCTAssertEqual(LatinLanguage.ordered([.english], leading: .french), [.english])
    }

    func testContextLanguagePicksTheLanguageThatKnowsTheWords() {
        let counts: [LatinLanguage: [String: Int]] = [
            .english: ["i": 80000, "am": 9000, "on": 20000, "a": 60000, "mean": 900],
            .french: ["je": 146000, "suis": 30000, "on": 50000, "a": 65000, "l'": 63000],
        ]
        let roman: Set = ["mean", "neak"]
        func language(_ words: [String], _ enabled: [LatinLanguage] = [.english, .french]) -> LatinLanguage? {
            TypingRules.contextLanguage(previous: words, enabled: enabled,
                                        count: { counts[$1]?[$0] ?? 0 }, isRomanSpelling: roman.contains)
        }
        XCTAssertEqual(language(["je", "suis"]), .french)
        // The sentence-start marker isn't a word: "I dont" at the start of a
        // note is still English.
        XCTAssertEqual(language(["<s>", "I"]), .english)
        XCTAssertEqual(language(["<s>", "je"]), .french)
        XCTAssertEqual(language(["I", "am"]), .english)
        XCTAssertEqual(language(["", "l’"]), .french)
        // Both know "on a": the one that knows it better leads.
        XCTAssertEqual(language(["on", "a"]), .french)
        XCTAssertNil(language(["neak", "mean"]))
        // Words both know ("continue a") stay in the sentence's language.
        func preferring(_ lead: LatinLanguage, _ words: [String]) -> LatinLanguage? {
            TypingRules.contextLanguage(previous: words, enabled: [.english, .french],
                                        count: { counts[$1]?[$0] ?? 0 }, isRomanSpelling: roman.contains,
                                        preferring: lead)
        }
        XCTAssertEqual(preferring(.english, ["on", "a"]), .english)
        XCTAssertEqual(preferring(.french, ["on", "a"]), .french)
        // A preference never claims words its language doesn't know.
        XCTAssertEqual(preferring(.french, ["I", "am"]), .english)
        XCTAssertNil(language(["je", "suis"], [.english]))
        XCTAssertNil(language(["", ""]))
        XCTAssertNil(language(["je", "ខ្ញុំ"]))
    }

    func testAccentVariantsAreOneSlip() {
        let d = { (a: String, b: String) in Levenshtein.distance(Array(a.unicodeScalars), Array(b.unicodeScalars)) }
        XCTAssertEqual(d("ca", "ça"), 1)
        XCTAssertEqual(d("etait", "était"), 1)
        XCTAssertEqual(d("dèjà", "déjà"), 1)
        XCTAssertEqual(d("ca", "ça"), d("ça", "ca"))
    }

    /// Accents are the held alternates of their base keys, so accented words
    /// swipe over the plain letters (était as e-t-a-i-t).
    func testAccentedWordsSwipeOverTheirBaseKeys() {
        let lexicon = SwipeLexicon(grid: KeyboardLayouts.grid(language: .english, page: .normal))
        XCTAssertEqual(lexicon.keySequence(of: "était"), lexicon.keySequence(of: "etait"))
        XCTAssertEqual(lexicon.keySequence(of: "ça"), lexicon.keySequence(of: "ca"))
        XCTAssertNotNil(lexicon.keySequence(of: "œuvre"))
    }
}
