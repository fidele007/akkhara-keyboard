import XCTest

/// Types on the real keyboard extension in the simulator, key by key, and
/// checks what space turns each word into. The simulator must have the
/// Akkhara keyboard added (Settings › General › Keyboard › Keyboards).
final class AutocorrectionUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        // Force English in the app so the Settings screens and the keyboard under test
        // use the same English labels the UI assertions expect.
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchArguments += ["-onboardingSeen", "YES"]
        app.launch()
        sleep(2)
    }

    /// The first of `candidates` on screen, scrolling down for it: the
    /// settings list builds rows only as they scroll into view.
    private func button(named candidates: [String], timeout: TimeInterval = 5) -> XCUIElement {
        for attempt in 0...4 {
            if attempt > 0 { app.swipeUp() }
            for candidate in candidates {
                let button = app.buttons[candidate]
                if button.waitForExistence(timeout: attempt == 0 ? timeout : 1) {
                    return button
                }
            }
        }

        let labels = allButtonLabels()
        XCTFail("No matching button found. Tried: \(candidates). Actual labels: \(labels)")
        return app.buttons.element(boundBy: 0)
    }

    /// Choose the real-word context model in Settings › Typing.
    private func chooseContextModel(_ name: String) {
        let typing = button(named: ["Typing"])
        // The list builds rows as they scroll into view.
        for _ in 0..<4 where !typing.exists { app.swipeUp() }
        XCTAssertTrue(typing.waitForExistence(timeout: 5), "no Typing row; buttons: \(allButtonLabels())")
        typing.tap()
        // Its label carries the current choice ("Context model, Word statistics").
        let picker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Context model' OR label CONTAINS 'Context model' OR label CONTAINS 'Context' ")).firstMatch
        for _ in 0..<4 where !picker.exists { app.swipeUp() }
        XCTAssertTrue(picker.waitForExistence(timeout: 5), "no Context model picker; buttons: \(allButtonLabels())")
        picker.tap()
        let model = app.buttons[name]
        XCTAssertTrue(model.waitForExistence(timeout: 5), "no model \(name); buttons: \(allButtonLabels())")
        model.tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        for _ in 0..<4 where !app.textViews["tryOut"].isHittable { app.swipeDown() }
    }

    /// Settings › Learning & dictionary › Forget learned words, so a test
    /// starts from nothing learned (the keyboard applies it as it appears).
    private func forgetLearnedWords() {
        let row = button(named: ["Learning & dictionary", "Learning and dictionary"])
        for _ in 0..<4 where !row.exists { app.swipeUp() }
        row.tap()
        let forget = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Forget learned words' OR label CONTAINS 'Forget' ")).firstMatch
        for _ in 0..<4 where !forget.isHittable { app.swipeUp() }
        XCTAssertTrue(forget.waitForExistence(timeout: 5), "no Forget learned words row; buttons: \(allButtonLabels())")
        forget.tap()
        app.buttons["Forget"].firstMatch.tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        for _ in 0..<4 where !app.textViews["tryOut"].isHittable { app.swipeDown() }
    }

    /// Open the try-out box on the Akkhara keyboard's Latin layout: the
    /// globe key until it's Akkhara's (only it has a Next Layout key), then
    /// Next Layout until it shows q.
    private func openKeyboard() {
        let field = app.textViews["tryOut"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        let ours = app.keys["Next Layout"]
        for _ in 0..<4 where !ours.waitForExistence(timeout: 3) {
            let globe = app.buttons["Next keyboard"]
            guard globe.exists else { break }
            globe.tap()
        }
        XCTAssertTrue(ours.waitForExistence(timeout: 5), "the Akkhara keyboard isn't showing")
        for _ in 0..<3 where !(app.keys["q"].exists || app.keys["Q"].exists) { ours.tap() }
        XCTAssertTrue(app.keys["q"].exists || app.keys["Q"].exists,
                      "no Latin layout; keys: \(app.keys.allElementsBoundByIndex.map(\.label))")
        // Its first launch builds the correction trees; give them a moment.
        sleep(3)
    }

    /// Tap the keys for `text`: letters by their label (either case, as the
    /// shift state shows them), " " as the space bar.
    private func type(_ text: String) {
        for character in text {
            if character == " " {
                app.keys["Space"].tap()
            } else {
                let lower = app.keys[String(character).lowercased()], upper = app.keys[String(character).uppercased()]
                (lower.exists ? lower : upper).tap()
            }
        }
        // The bar's lookup runs off the main thread; let it settle.
        Thread.sleep(forTimeInterval: 0.6)
    }

    private var text: String { app.textViews["tryOut"].value as? String ?? "" }

    private func clear() {
        let delete = app.keys["Delete"]
        while !text.isEmpty { delete.tap() }
    }

    private func allButtonLabels() -> [String] {
        guard let root = try? app.snapshot() else { return [] }
        var labels: [String] = []
        func walk(_ node: XCUIElementSnapshot) {
            if node.elementType == .button { labels.append(node.label) }
            node.children.forEach(walk)
        }
        walk(root)
        return labels
    }

    /// The suggestion bar's buttons, from one snapshot (it redraws as
    /// lookups land, so walking live elements races it).
    private func barLabels() -> [String] {
        guard let root = try? app.snapshot() else { return [] }
        var labels: [String] = []
        func walk(_ node: XCUIElementSnapshot) {
            if node.elementType == .button, !node.label.isEmpty { labels.append(node.label) }
            node.children.forEach(walk)
        }
        walk(root)
        if let logo = labels.firstIndex(of: "akkhara logo") { labels.removeFirst(logo + 1) }
        return Array(labels.prefix(8))
    }

    /// Each sentence typed, then space: what it reads as.
    private func assertTyping(_ cases: [(typed: String, expected: String)],
                              file: StaticString = #filePath, line: UInt = #line) {
        var failures: [String] = []
        for (typed, expected) in cases {
            clear()
            type(typed)
            let bar = barLabels()
            type(" ")
            let got = text.trimmingCharacters(in: .whitespaces)
            if got != expected { failures.append("\(typed) → \(got), expected \(expected) (bar: \(bar))") }
        }
        XCTAssert(failures.isEmpty, failures.joined(separator: "\n"), file: file, line: line)
    }

    /// With French leading the sentence (Ce n'est pas un), the English word
    /// problem becomes French problème on space: the French dictionary holds
    /// problem itself (9 uses against 1,993), which must not stop it.
    /// Needs French enabled in the App Group's key_latin_languages.
    func testFrenchContextCorrectsAnEnglishLookalike() {
        openKeyboard()
        clear()
        type("ce n")
        app.keys["123"].tap()
        app.keys["'"].tap()
        type("est pas un problem ")
        XCTAssertEqual(text.trimmingCharacters(in: .whitespaces), "Ce n’est pas un problème")
    }

    private let misspellings = [
        ("How should I tesy", "How should I test"),
        ("How should I test thr", "How should I test the"),
        ("I went to thr", "I went to the"),
        ("Thr", "The"),
        ("Thr best way", "The best way"),
        ("What is thr", "What is the"),
        ("Open thr door", "Open the door"),
        ("This is thr", "This is the"),
        ("Thisis", "This is"),
    ]

    /// Khmer is seldom spaced, so a typo is fixed as you type, without a
    /// space: once the word after it is whole and the next one begun
    /// (KhmerAutocorrect.correctRun, settled). ន is a NiDA neighbour of ប.
    /// The bar then offers the text as typed, which puts it back.
    func testKhmerTypoIsFixedAsYouType() {
        // The undo at the end keeps the typo, which a later run would then leave alone.
        forgetLearnedWords()
        openKeyboard()
        let next = app.keys["Next Layout"]
        for _ in 0..<3 where !app.keys["ក"].exists { next.tap() }
        XCTAssertTrue(app.keys["ក"].exists, "no Khmer layout; keys: \(app.keys.allElementsBoundByIndex.map(\.label))")
        clear()
        // Key by key: one per scalar, not per grapheme (នើ is two keys).
        for character in "នើយោងតាម".unicodeScalars {
            let key = app.keys[String(character)]
            XCTAssertTrue(key.exists, "no key \(character)")
            key.tap()
        }
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(text, "បើយោងតាម", "bar: \(barLabels())")

        let typed = app.buttons.matching(NSPredicate(format: "label CONTAINS 'នើយោងតាម'")).firstMatch
        XCTAssertTrue(typed.waitForExistence(timeout: 3), "no undo in the bar: \(barLabels())")
        typed.tap()
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertEqual(text, "នើយោងតាម")
    }

    /// Roman Khmer is converted by the whole sentence, not just the two
    /// words before (the Khmer LSTM): after កុំ "don't", te is ទេ, not the
    /// question word តើ the n-gram counts favour; a year asked is អី, not នៃ.
    func testRomanIsConvertedByTheWholeSentence() {
        forgetLearnedWords()
        openKeyboard()
        assertTyping([("kom chhlaeuy tha te", "កុំឆ្លើយថាទេ"), ("aun kert chnam ey", "អូនកើតឆ្នាំអី"),
                      ("knhom min tov te", "ខ្ញុំមិនទៅទេ")])
    }

    /// Brand names stay Latin after Khmer, with the Khmer still in the bar;
    /// place names keep converting.
    func testBrandNamesStayLatinAfterKhmer() {
        forgetLearnedWords()
        openKeyboard()
        clear()
        type("knhom tov disney")
        XCTAssertTrue(app.buttons["ឌីស្នី"].firstMatch.waitForExistence(timeout: 5)
                      || app.buttons["ឌីសនីយ៍"].firstMatch.exists, "bar: \(barLabels())")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "disney after Khmer"
        shot.lifetime = .keepAlways
        add(shot)
        type(" ")
        XCTAssertTrue(text.lowercased().contains("disney"), text)
        clear()
        type("knhom tov japan ")
        XCTAssertTrue(text.contains("ជប៉ុន"), text)
    }

    func testPickingRomanSuggestionPreservesLeadingNumber() {
        openKeyboard()
        clear()
        app.keys["123"].tap()
        type("12")
        app.keys["ABC"].tap()
        type("barn")
        XCTAssertEqual(text, "12barn")
        let candidate = app.buttons["បាន"]
        XCTAssertTrue(candidate.waitForExistence(timeout: 5), "bar: \(barLabels())")
        candidate.tap()
        XCTAssertEqual(text, "12បាន")
    }

    /// A name the dictionary lacks, kept by tapping it as typed in the bar,
    /// is learned: a typo of it is then corrected to it.
    func testAKeptWordIsLearnedAndTyposOfItAreCorrectedToIt() {
        forgetLearnedWords()
        openKeyboard()
        clear()
        type("I love sokha")
        let typed = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'sokha' OR label CONTAINS[c] 'sokha' ")).firstMatch
        XCTAssertTrue(typed.waitForExistence(timeout: 3), "bar: \(barLabels())")
        typed.tap()
        XCTAssertEqual(text.trimmingCharacters(in: .whitespaces), "I love sokha")
        assertTyping([("I love sokhs", "I love sokha")])
    }

    /// Picking a recasing of a word from the bar (ios → iOS) twice teaches
    /// it like any other pick: space then corrects it, at a sentence start too.
    func testPickingARecasingTwiceCorrectsToIt() {
        forgetLearnedWords()
        openKeyboard()
        for _ in 0..<2 {
            clear()
            type("I use ios")
            let pick = app.buttons.matching(NSPredicate(format: "label CONTAINS 'iOS'")).firstMatch
            XCTAssertTrue(pick.waitForExistence(timeout: 3), "bar: \(barLabels())")
            pick.tap()
        }
        assertTyping([("I use ios", "I use iOS"), ("Ios is", "iOS is")])
    }

    /// "take us" became "take U's" once U's, right beside "us" in the bar,
    /// had been picked twice by mistake. Learned words are kept, so an
    /// older {"us":"U's"} in learned-corrections.json is checked too.
    func testUsIsLeftAloneWhateverWasPicked() {
        openKeyboard()
        for _ in 0..<2 {
            clear()
            type("He can take us")
            let pick = app.buttons["U's"]
            let isOffered = pick.waitForExistence(timeout: 5) && pick.isHittable
            attachScreen()
            if isOffered { pick.tap() }
        }
        clear()
        type("He can take us")
        attachScreen()
        type(" ")
        attachScreen()
        XCTAssertEqual(text, "He can take us ")
    }

    /// A pick for a real word teaches a correction only the sentence can
    /// call for; one for a misspelling applies everywhere. Needs
    /// {"us":"US","form":"from","its":"it's","tesy":"rest"} in the keyboard's
    /// learned-corrections.json.
    func testLearnedCorrectionsOfRealWordsFollowTheSentence() throws {
        openKeyboard()
        clear()
        type("We had a tesy ")
        try XCTSkipUnless(text == "We had a rest ", "no learned corrections seeded: \(text)")
        for (typed, wanted) in [("He came form", "He came from "), ("Fill the form", "Fill the form "),
                                ("I think its", "I think it's "), ("One of its", "One of its "),
                                ("He can take us", "He can take us ")] {
            clear()
            type(typed + " ")
            attachScreen()
            XCTAssertEqual(text, wanted)
        }
    }

    private func attachScreen() {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// "any" was corrected to a wrongly learned aN, and dayoffs to layoffs.
    /// Learned words are kept, so the first can be checked with {"any":"aN"}
    /// in the keyboard's learned-corrections.json.
    func testAnyIsLeftAloneAndDayoffsIsDaysOff() {
        openKeyboard()
        for (typed, wanted) in [("Do you have any", "Do you have any "),
                                ("Do you have any dayoffs", "Do you have any days off "),
                                ("Do you have any day offs", "Do you have any days off ")] {
            clear()
            type(typed)
            attachScreen()
            type(" ")
            XCTAssertEqual(text, wanted)
        }
    }

    /// A word picked by mistake (tesy → rest) is corrected to until the user
    /// goes back on it, here by deleting the correction and typing tesy again.
    /// Needs {"tesy":"rest"} in the keyboard's learned-corrections.json.
    func testRetypingACorrectedWordUnlearnsThePick() throws {
        openKeyboard()
        clear()
        type("We had a tesy ")
        try XCTSkipUnless(text == "We had a rest ", "no learned correction seeded: \(text)")
        for _ in 0..<5 { app.keys["Delete"].tap() }
        XCTAssertEqual(text, "We had a ")
        type("tesy")
        attachScreen()
        type(" ")
        XCTAssertEqual(text, "We had a tesy ", "the user typed it again")
        clear()
        type("We had a tesy ")
        XCTAssertNotEqual(text, "We had a rest ", "unlearned")
    }

    /// Undo an auto-correction (Delete, then the word as typed in the bar):
    /// only that correction is barred. Going on with the word keeps it;
    /// editing it instead leaves it a misspelling.
    /// Putting the cursor back on a corrected word in the middle of a phrase offers the word as typed.
    func testCursorOnAnEarlierCorrectedWordOffersTheOriginal() {
        forgetLearnedWords()
        openKeyboard()
        clear()
        type("Today nov CM ")
        let corrected = text
        XCTAssertTrue(corrected.hasPrefix("Today no "), "nov should be corrected to no first: \(corrected)")
        let field = app.textViews["tryOut"]
        var offered = false
        for step in stride(from: 0.04, through: 0.7, by: 0.03) {
            field.coordinate(withNormalizedOffset: CGVector(dx: step, dy: 0.1)).tap()
            Thread.sleep(forTimeInterval: 0.6)
            let bar = app.buttons.matching(NSPredicate(format: "label CONTAINS 'nov' OR label IN {'no','one','now','not'}")).allElementsBoundByIndex.map(\.label)
            if bar.contains(where: { $0.contains("nov") }) { offered = true; break }
        }
        XCTAssertTrue(offered, "no original nov in the bar")
    }

    func testUndoingACorrectionBarsItAndGoingOnKeepsTheWord() {
        forgetLearnedWords()
        openKeyboard()
        func undo(_ typed: String) {
            app.keys["Delete"].tap()
            let original = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", typed)).firstMatch
            XCTAssertTrue(original.waitForExistence(timeout: 3), "no undo in the bar: \(barLabels())")
            original.tap()
            Thread.sleep(forTimeInterval: 0.6)
        }
        clear()
        type("I went to thr ")
        XCTAssertEqual(text, "I went to the ")
        undo("thr")
        XCTAssertEqual(text, "I went to thr ")
        // Edited, not gone on with: barred from the. (It isn't kept either,
        // which shows only in the app's word list; no rival is sure enough
        // here, so it stays thr.)
        clear()
        type("I went to thr ")
        XCTAssertNotEqual(text.trimmingCharacters(in: .whitespaces), "I went to the", "the was undone")

        // Gone on with: kept as typed.
        clear()
        type("We saw sokhs ")
        let corrected = text
        XCTAssertNotEqual(corrected, "We saw sokhs ", "sokhs should be corrected first")
        undo("sokhs")
        type("today ")
        clear()
        type("We saw sokhs ")
        XCTAssertEqual(text, "We saw sokhs ")
    }

    func testMisspellingsAreCorrectedWithWordStatistics() {
        chooseContextModel("Word statistics")
        openKeyboard()
        assertTyping(misspellings)
    }

    func testMisspellingsAreCorrectedWithTheNeuralModel() {
        chooseContextModel("Neural model")
        openKeyboard()
        assertTyping(misspellings + [
            // Real words the next word rules out.
            ("I came form the office", "I came from the office"),
            ("I would like yo go home", "I would like to go home"),
            // A dropped apostrophe the sentence start rules out, which then
            // gives the next slip its context.
            ("Ill be tight back", "I'll be right back"),
        ])
    }

    /// French holds a few of every common English word (go 170, to 767),
    /// which must not keep the model from judging them in an English
    /// sentence. Needs French enabled in the App Group's key_latin_languages.
    func testEnglishSlipsAreFixedWithFrenchEnabled() {
        chooseContextModel("Neural model")
        openKeyboard()
        assertTyping([
            ("Why do I need go publish", "Why do I need to publish"),
            ("I need to go home", "I need to go home"),
        ])
    }

    /// "On" and "a" are words of both languages, so English may lead: a pair
    /// French knows (on va) still isn't bent into an English one (on a).
    /// Needs French enabled in the App Group's key_latin_languages.
    func testFrenchPairsAreLeftAloneWhenEnglishLeads() {
        openKeyboard()
        assertTyping([
            ("I need to go home", "I need to go home"),
            ("On va au", "On va au"),
            ("I need to go home", "I need to go home"),
            ("On dit que", "On dit que"),
            ("I disent know", "I didn't know"),
        ])
    }

    /// A run-together word the user typed on purpose (a bundle id) is
    /// learned, but doesn't swallow the two words typed apart.
    func testALearnedWordDoesNotJoinTwoWords() {
        forgetLearnedWords()
        openKeyboard()
        // A word no dictionary knows is learned from its second use.
        assertTyping([("akkharakeyboard", "Akkharakeyboard"), ("akkharakeyboard", "Akkharakeyboard"),
                      ("By akkhara keyboard", "By Akkhara keyboard"),
                      ("I think th is", "I think this"), ("A big pro lem", "A big problem")])
    }

    /// Two picks of a word for a spelling only the user writes (salar → សាលា)
    /// make Space convert it, though another word was picked for it before.
    /// The dictionary must not know the spelling, or the picks count another way.
    func testAStrayPickDoesNotHoldBackALearnedSpelling() {
        forgetLearnedWords()
        openKeyboard()
        for word in ["សារ", "សាលា", "សាលា"] {
            clear()
            type("tov salar")
            XCTAssertEqual(text, "ទៅsalar")
            let pick = app.buttons[word].firstMatch
            XCTAssertTrue(pick.waitForExistence(timeout: 5), "no \(word) in the bar: \(barLabels())")
            pick.tap()
            XCTAssertEqual(text, "ទៅ" + word)
        }
        clear()
        type("tov salar")
        attachScreen()
        type(" ")
        attachScreen()
        XCTAssertEqual(text, "ទៅសាលា")
    }

    /// neak (អ្នក / នាក់) stays in Latin after Khmer; with tov typed the bar
    /// offers both as one, and a pick teaches each word, not the phrase.
    func testLeftoverRomanWordsAreOfferedTogether() {
        forgetLearnedWords()
        openKeyboard()
        for (typed, left, phrase, full) in [("knhom neak tov", "ខ្ញុំneak tov", "អ្នកទៅ", "ខ្ញុំអ្នកទៅ"),
                                            ("kum pruoy na", "kum pruoy na", "កុំព្រួយណា", "កុំព្រួយណា")] {
            clear()
            type(typed)
            XCTAssertEqual(text.lowercased(), left)
            let pick = app.buttons[phrase].firstMatch
            XCTAssertTrue(pick.waitForExistence(timeout: 10), "no \(phrase) in the bar: \(barLabels())")
            attachScreen()
            pick.tap()
            XCTAssertEqual(text, full)
            attachScreen()
        }
        clear()
        type("tov")
        XCTAssertTrue(app.buttons["ទៅ"].firstMatch.waitForExistence(timeout: 5), "bar: \(barLabels())")
        XCTAssertFalse(app.buttons["អ្នកទៅ"].exists, "the phrase was learned for tov: \(barLabels())")
        clear()
    }

    /// "na" spells ណា and នរណា: the sentence decides which one the bar leads with.
    func testNaFollowsTheSentence() {
        openKeyboard()
        for (before, expected, other) in [("kmean ", "នរណា", "ណា"), ("pel ", "ណា", "នរណា")] {
            clear()
            type(before + "na")
            // The typed word (quoted when Space would convert it) shows once "na" itself is
            // looked up; until then the bar holds next-word guesses, which can include the same words.
            let typed = app.buttons.matching(NSPredicate(format: "label == 'na' OR label == '«na»'")).firstMatch
            XCTAssertTrue(typed.waitForExistence(timeout: 10), "no na after \(before)")
            let lead = app.buttons[expected].firstMatch, rival = app.buttons[other].firstMatch
            XCTAssertTrue(lead.waitForExistence(timeout: 5), "no \(expected) after \(before)")
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "na after \(before)"
            shot.lifetime = .keepAlways
            add(shot)
            // The other word may sit past the bar's end, in the expandable list.
            if rival.exists { XCTAssertLessThan(lead.frame.minX, rival.frame.minX, "text: \(text)") }
        }
        clear()
    }

    /// A custom mapping of a Latin word (im, to) waits in the bar when no Khmer
    /// comes before it, and converts after Khmer; one of no Latin word (zkh)
    /// always converts. Needs the App Group's key_custom_mappings seeded with
    /// im → អ៊ឹម, to → តូ and zkh → ខ្មែរ.
    func testACustomMappingYieldsToALatinWordWithoutContext() {
        forgetLearnedWords()
        openKeyboard()
        clear()
        type("im")
        XCTAssertTrue(app.buttons["អ៊ឹម"].firstMatch.waitForExistence(timeout: 5), "bar: \(barLabels())")
        attachScreen()
        assertTyping([("im", "I'm"), ("to", "To"), ("zkh", "ខ្មែរ"),
                      ("knhom im", "ខ្ញុំអ៊ឹម"), ("knhom to", "ខ្ញុំតូ")])
        clear()
    }
}
