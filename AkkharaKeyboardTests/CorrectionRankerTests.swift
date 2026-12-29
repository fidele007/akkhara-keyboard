import XCTest
@testable import AkkharaKeyboard

final class CorrectionRankerTests: XCTestCase {

    /// English auto-correction's top pick on the shipped dictionary, searched
    /// and capped as `AkkharaCorrector.latinCorrections` does.
    func testEnglishCorrectionsUseTheWordsBefore() throws {
        let (dictionary, tree, special) = try shippedEnglish()

        let cases: [(prevOne: String, prevTwo: String, typed: String, expected: String)] = [
            ("<s>", "i", "dont", "don't"),     // a dropped apostrophe
            ("<s>", "i", "cant", "can't"),
            ("<s>", "<s>", "im", "I'm"),
            ("<s>", "<s>", "teh", "the"),
            ("do", "you", "wnat", "want"),
            ("<s>", "you", "tbjnk", "think"),
            ("want", "me", "tp", "to"),
            ("<s>", "i", "hve", "have"),
            ("<s>", "<s>", "thsi", "this"),    // swapped letters
            ("i", "want", "ot", "to"),
            ("<s>", "<s>", "waht", "what"),
            ("<s>", "i", "thnik", "think"),
            ("<s>", "we", "shoudl", "should"),
            ("can", "you", "hlep", "help"),
            ("<s>", "i", "disent", "didn't"),  // French "they say", in English
        ]
        for c in cases {
            let top = autocorrection(c.typed, prevOne: c.prevOne, prevTwo: c.prevTwo, lang: AkkharaDictionary.langEnglish,
                                     dictionary: dictionary, tree: tree, special: special)
            XCTAssertEqual(top, c.expected, "\(c.prevOne) \(c.prevTwo) \(c.typed)")
        }
    }

    /// A word the corpus barely knows next to its apostrophe twin is a
    /// misspelling of it, whatever the system spell checker makes of it
    /// (SuggestionProvider.isValid). A typed apostrophe or a real word with a
    /// rarer twin is left alone.
    func testDroppedApostrophesReadAsMisspellingsOfTheirTwin() throws {
        let (dictionary, tree, special) = try shippedEnglish()
        func count(_ word: String) -> Int {
            let lower = word.lowercased()
            return dictionary.counts(for: [lower], gram: 1, lang: AkkharaDictionary.langEnglish)[lower] ?? 0
        }
        func twin(_ typed: String) -> String? {
            let candidates = LatinRanker.corrections(
                dictionary: dictionary, tree: tree, misspelling: typed.lowercased(),
                lang: AkkharaDictionary.langEnglish,
                tolerance: LatinRanker.autocorrectMaxTypos(for: typed),
                maxTypos: LatinRanker.autocorrectMaxTypos(for: typed), margin: LatinRanker.autocorrectMargin,
                prevOne: "<s>", prevTwo: "<s>", isStartSentence: false, specialCases: special)
            return LatinRanker.misspelledTwin(of: typed, among: candidates, count: count)
        }
        XCTAssertEqual(twin("dont"), "don't")
        XCTAssertEqual(twin("cant"), "can't")
        XCTAssertEqual(twin("thats"), "that's")
        XCTAssertEqual(twin("heres"), "here's")
        XCTAssertEqual(twin("wont"), "won't")
        // Capitalised, as auto-capitalisation types them: the spell checker
        // accepts "Im" and "Cant" where it rejects "im" and "cant".
        XCTAssertEqual(twin("Im")?.lowercased(), "i'm")
        XCTAssertEqual(twin("Cant")?.lowercased(), "can't")
        XCTAssertNil(twin("hand's"))    // a typed possessive, not its plural
        XCTAssertNil(twin("shell"))     // a real word: its twin is only 7x commoner
        XCTAssertNil(twin("dads"))      // 12x
        XCTAssertNil(twin("bonjour"))   // no twin at all
    }

    /// A long word three typos out is still corrected (indivusally), a short
    /// one is not, and a word the typed text merely begins is left alone.
    func testLongWordsBridgeThreeTypos() throws {
        let (dictionary, tree, special) = try shippedEnglish()
        XCTAssertEqual(autocorrection("indivusally", prevOne: "it", prevTwo: "correct", lang: AkkharaDictionary.langEnglish,
                                      dictionary: dictionary, tree: tree, special: special)?.lowercased(), "individually")
        XCTAssertEqual(LatinRanker.autocorrectMaxTypos(for: "individual"), 3)
        XCTAssertEqual(LatinRanker.autocorrectMaxTypos(for: "individua"), 3)
        XCTAssertEqual(LatinRanker.autocorrectMaxTypos(for: "individu"), 2)
    }

    /// Real words the context rules out, on the shipped dictionary.
    func testRealWordCorrectionOnlyWhenTheContextRulesTheWordOut() throws {
        let (dictionary, tree, special) = try shippedEnglish()
        let cases: [(prevOne: String, prevTwo: String, typed: String, expected: String?)] = [
            ("do", "you", "wang", "want"),
            ("want", "me", "yo", "to"),
            ("<s>", "<s>", "yo", nil),       // "Yo, what's up" is seen text
            ("do", "you", "want", nil),      // right already
            ("i", "met", "wang", nil),       // nothing strongly predicted
            ("to", "buy", "an", nil),        // common: "to buy an" is merely rare
            ("i", "know", "an", nil),
            ("<s>", "<s>", "ill", "I'll"),   // apostrophe twin, 3,622 to 6
            ("i'll", "be", "tight", "right"),
            ("i'm", "so", "ill", nil),       // the word itself fits
            ("he", "was", "ill", nil),
        ]
        for c in cases {
            let fix = CorrectionRanker.realWordCorrection(dictionary: dictionary, tree: tree, word: c.typed,
                                                          prevOne: c.prevOne, prevTwo: c.prevTwo,
                                                          specialCases: special)
            XCTAssertEqual(fix, c.expected, "\(c.prevOne) \(c.prevTwo) \(c.typed)")
        }
    }

    /// French auto-correction's top pick on the shipped dictionary: missing
    /// accents are the lightest slip, and elisions are words of their own.
    func testFrenchCorrectionsRestoreAccents() throws {
        let (dictionary, tree, special) = try shipped(AkkharaDictionary.langFrench)
        let cases: [(prevOne: String, prevTwo: String, typed: String, expected: String)] = [
            ("<s>", "c'", "etait", "était"),
            ("je", "suis", "tres", "très"),
            ("c'", "est", "deja", "déjà"),
            ("<s>", "<s>", "ca", "ça"),
            ("je", "suis", "desole", "désolé"),
            ("<s>", "<s>", "peut-etre", "peut-être"),
            ("<s>", "<s>", "aujourdhui", "aujourd'hui"),
            ("<s>", "je", "vuex", "veux"),
            ("à", "l'", "heurr", "heure"),
            ("<s>", "merci", "beaucop", "beaucoup"),
        ]
        for c in cases {
            let top = autocorrection(c.typed, prevOne: c.prevOne, prevTwo: c.prevTwo, lang: AkkharaDictionary.langFrench,
                                     dictionary: dictionary, tree: tree, special: special)
            XCTAssertEqual(top, c.expected, "\(c.prevOne) \(c.prevTwo) \(c.typed)")
        }
    }

    func testFrenchDataShape() throws {
        let (dictionary, _, special) = try shipped(AkkharaDictionary.langFrench)
        XCTAssertEqual(special["paris"], "Paris")
        XCTAssertNotNil(dictionary.counts(for: ["<s>"], gram: 1, lang: AkkharaDictionary.langFrench)["<s>"])
        XCTAssertTrue(dictionary.completions(prefix: "bonj", lang: AkkharaDictionary.langFrench, limit: 3)
            .contains("bonjour"))
        XCTAssertTrue(dictionary.nextWords(prevOne: "je", prevTwo: "t'", langs: [AkkharaDictionary.langFrench],
                                           limit: 3).contains("aime"))
        // French next words leave English out, and the reverse.
        XCTAssertFalse(dictionary.nextWords(prevOne: "<s>", prevTwo: "<s>", langs: [AkkharaDictionary.langEnglish],
                                            limit: 6).contains("je"))
    }

    /// A real word one enabled language knows well is never rewritten into
    /// another's word (English "one" → French "on", "not" → "no"), at a
    /// sentence start where the leading language predicts its neighbours.
    func testRealWordsOfAnotherLanguageAreNotRewritten() throws {
        let english = try shipped(AkkharaDictionary.langEnglish)
        let french = try shipped(AkkharaDictionary.langFrench)
        for (name, lead, other, leadLang, otherLang) in [
            ("French leads", french, english, AkkharaDictionary.langFrench, AkkharaDictionary.langEnglish),
            ("English leads", english, french, AkkharaDictionary.langEnglish, AkkharaDictionary.langFrench)] {
            var words: [String] = []
            other.0.forEachUnigram(lang: otherLang) { word, _, count in
                if count >= CorrectionRanker.wellKnownElsewhere { words.append(word) }
            }
            var rewritten = 0
            for w in words where w.count > 1 && w.allSatisfy(\.isLetter) {
                // Without `others`, the lead language's real-word correction does rewrite some.
                if CorrectionRanker.realWordCorrection(dictionary: lead.0, tree: lead.1, word: w, prevOne: "<s>",
                                                       prevTwo: "<s>", lang: leadLang, specialCases: lead.2) != nil {
                    rewritten += 1
                }
                XCTAssertNil(CorrectionRanker.realWordCorrection(
                    dictionary: lead.0, tree: lead.1, word: w, prevOne: "<s>", prevTwo: "<s>", lang: leadLang,
                    others: [otherLang], specialCases: lead.2), "\(name): \(w)")
            }
            XCTAssertGreaterThan(rewritten, 100, "\(name): the sweep no longer exercises the guard")
        }
    }

    /// Everyday English words are English in an English sentence, whatever
    /// few the French counts hold; words of both languages stay protected.
    func testEverydayWordsBelongToTheSentencesLanguage() throws {
        let (dictionary, _, _) = try shipped(AkkharaDictionary.langEnglish)
        func isFrench(_ word: String) -> Bool {
            let count = { dictionary.counts(for: [word], gram: 1, lang: $0)[word] ?? 0 }
            return CorrectionRanker.belongsElsewhere(count: count(AkkharaDictionary.langFrench),
                                                     leadCount: count(AkkharaDictionary.langEnglish))
        }
        for word in ["go", "to", "you", "it", "is", "all", "now", "from"] { XCTAssertFalse(isFrench(word), word) }
        for word in ["on", "me", "son", "place", "car", "va", "dans"] { XCTAssertTrue(isFrench(word), word) }
    }

    /// A pair another enabled language knows (on va) keeps its word, unless
    /// the sentence's language knows its own pair far better (on the).
    func testPairsOfAnotherLanguageAreLeftAlone() throws {
        let (dictionary, _, _) = try shipped(AkkharaDictionary.langEnglish)
        func isFrench(_ previous: String, _ word: String, over pick: String) -> Bool {
            CorrectionRanker.isPairElsewhere(dictionary: dictionary, previous: previous, word: word, pick: pick,
                                             lang: AkkharaDictionary.langEnglish, others: [AkkharaDictionary.langFrench])
        }
        for (previous, word, pick) in [("on", "va", "a"), ("on", "dit", "it"), ("car", "il", "i"), ("a", "changé", "change")] {
            XCTAssertTrue(isFrench(previous, word, over: pick), "\(previous) \(word)")
        }
        for (previous, word, pick) in [("i", "disent", "didn't"), ("on", "tue", "the"), ("i", "dont", "don't")] {
            XCTAssertFalse(isFrench(previous, word, over: pick), "\(previous) \(word)")
        }
    }

    /// The app's own name is a word of both languages, so it's never
    /// corrected (the spell checker would make it Akshara).
    func testAkkharaIsLeftAlone() throws {
        for lang in [AkkharaDictionary.langEnglish, AkkharaDictionary.langFrench] {
            let (dictionary, tree, special) = try shipped(lang)
            let top = LatinRanker.corrections(dictionary: dictionary, tree: tree, misspelling: "akkhara", lang: lang,
                                              tolerance: 2, maxTypos: 2, margin: LatinRanker.autocorrectMargin,
                                              prevOne: "testing", prevTwo: "the", isStartSentence: false,
                                              specialCases: special).first
            XCTAssertEqual(top, "Akkhara")
        }
    }

    /// What SuggestionProvider.autocorrection makes of a misspelled word:
    /// AkkharaCorrector.latinCorrections' first candidate, or, when that's the
    /// typed word itself, a real-word correction.
    private func autocorrection(_ typed: String, prevOne: String, prevTwo: String, lang: Int32,
                                dictionary: AkkharaDictionary, tree: BKTree, special: [String: String]) -> String? {
        let top = LatinRanker.corrections(dictionary: dictionary, tree: tree, misspelling: typed, lang: lang,
                                          tolerance: LatinRanker.autocorrectMaxTypos(for: typed),
                                          maxTypos: LatinRanker.autocorrectMaxTypos(for: typed),
                                          margin: LatinRanker.autocorrectMargin,
                                          prevOne: prevOne, prevTwo: prevTwo, isStartSentence: false,
                                          specialCases: special).first
        guard top?.caseInsensitiveCompare(typed) == .orderedSame else { return top }
        return CorrectionRanker.realWordCorrection(dictionary: dictionary, tree: tree, word: typed,
                                                   prevOne: prevOne, prevTwo: prevTwo, lang: lang,
                                                   specialCases: special)
    }

    /// Prints what typing a long word costs per letter: the tree search alone,
    /// and the whole correction around it (tolerance as autocorrect uses it).
    func testCorrectionCostByLength() throws {
        let (dictionary, tree, special) = try shippedEnglish()
        func ms(_ body: () -> Void) -> Double {
            let start = DispatchTime.now().uptimeNanoseconds
            body()
            return Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        }
        for word in ["afternoon", "everything", "tomorrow"] {
            for end in 1...word.count {
                let typed = String(word.prefix(end)), tolerance = LatinRanker.autocorrectMaxTypos(for: typed)
                var hits = 0
                let search = ms { hits = tree.search(Array(typed.unicodeScalars), tolerance: tolerance).count }
                let whole = ms {
                    _ = LatinRanker.corrections(
                        dictionary: dictionary, tree: tree, misspelling: typed,
                        lang: AkkharaDictionary.langEnglish, tolerance: tolerance, maxTypos: tolerance,
                        margin: LatinRanker.autocorrectMargin, prevOne: "<s>", prevTwo: "<s>",
                        isStartSentence: false, specialCases: special)
                }
                print(String(format: "COST %@ tol %d: search %.1f ms (%d hits), corrections %.1f ms", typed, tolerance, search, hits, whole))
            }
        }
    }

    private func shippedEnglish() throws -> (AkkharaDictionary, BKTree, [String: String]) {
        try shipped(AkkharaDictionary.langEnglish)
    }

    private func shipped(_ lang: Int32) throws -> (AkkharaDictionary, BKTree, [String: String]) {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let path = root.appendingPathComponent("AkkharaKeyboardExtension/akkhara.sqlite").path
        let dictionary = try XCTUnwrap(AkkharaDictionary(path: path), "akkhara.sqlite not readable at \(path)")
        let tree = BKTree()
        var special: [String: String] = [:]
        dictionary.forEachUnigram(lang: lang) { word, other, _ in
            LatinRanker.add(word, to: tree)
            if !other.isEmpty { special[word] = other }
        }
        return (dictionary, tree, special)
    }
}
