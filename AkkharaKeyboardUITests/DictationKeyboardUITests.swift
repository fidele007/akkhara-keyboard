import XCTest

/// The keyboard's side of dictation, against the app's FakeDictationSession (-fakeDictation):
/// the panel shows, the pill finishes, and the delivered text lands in the field.
final class DictationKeyboardUITests: XCTestCase {
    private var app: XCUIApplication!

    private func post(_ name: String) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName(name as CFString), nil, nil, true)
    }

    /// Without typo correction, a finished phrase is in the field while dictation goes on; finishing adds only the rest.
    func testFinishedPhraseIsInsertedWhileListening() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-onboardingSeen", "YES", "-fakeDictation",
                               "-fakeDictationFirstPhrase", "ខ្ញុំចង់ទៅ", "-fakeDictationText", "ផ្សារ"]
        app.launch()
        app.buttons["English"].tap()
        let field = app.textViews["tryOut"]
        field.tap()
        let action = app.buttons["suggestionBarAction"]
        for _ in 0..<4 where !action.waitForExistence(timeout: 2) {
            let globe = app.buttons["Next keyboard"]
            if globe.exists { globe.tap() }
        }
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        post("com.forcefidele.akkhara-keyboard.test.listening")
        let pill = app.buttons["Finish dictation"]
        XCTAssertTrue(pill.waitForExistence(timeout: 5))

        expectation(for: NSPredicate(format: "value == %@", "ខ្ញុំចង់ទៅ"), evaluatedWith: field)
        waitForExpectations(timeout: 10)
        XCTAssertTrue(pill.exists, "still listening")
        pill.tap()
        expectation(for: NSPredicate(format: "value == %@", "ខ្ញុំចង់ទៅ ផ្សារ"), evaluatedWith: field)
        waitForExpectations(timeout: 10)
        XCTAssertFalse(pill.waitForExistence(timeout: 2))
    }

    func testFinishInsertsTheDictatedText() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-onboardingSeen", "YES", "-fakeDictation"]
        app.launch()
        app.buttons["English"].tap()
        let field = app.textViews["tryOut"]
        field.tap()
        let action = app.buttons["suggestionBarAction"]
        for _ in 0..<4 where !action.waitForExistence(timeout: 2) {
            let globe = app.buttons["Next keyboard"]
            if globe.exists { globe.tap() }
        }
        XCTAssertTrue(action.waitForExistence(timeout: 5))

        post("com.forcefidele.akkhara-keyboard.test.listening")
        let pill = app.buttons["Finish dictation"]
        XCTAssertTrue(pill.waitForExistence(timeout: 5), "the panel appears while the app is listening")
        // The bars keep moving with the level the app shares.
        let bars = app.otherElements["dictationLevel"]
        XCTAssertTrue(bars.waitForExistence(timeout: 2))
        let a = bars.screenshot().pngRepresentation
        Thread.sleep(forTimeInterval: 0.4)
        XCTAssertNotEqual(a, bars.screenshot().pngRepresentation)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "Listening"; shot.lifetime = .keepAlways; add(shot)

        pill.tap()
        // The fake app answers finish with a second of processing, then the text.

        let predicate = NSPredicate(format: "value CONTAINS %@", "សួស្តី")
        expectation(for: predicate, evaluatedWith: field)
        waitForExpectations(timeout: 10)
        XCTAssertFalse(pill.waitForExistence(timeout: 2), "the panel closes once the text is delivered")
    }

    /// A misheard word (នែះ) is underlined after finishing; tapping it offers នេះ, and Insert puts the fixed text in.
    func testReviewFixesADoubtfulWord() throws {
        let field = dictate("ខ្ញុំចង់ទៅផ្សារថ្ងៃនែះ")

        let doubt = app.buttons["doubtfulWord"]
        XCTAssertTrue(doubt.waitForExistence(timeout: 10), "the misheard word is underlined")
        XCTAssertEqual(doubt.label, "នែះ")
        // The tap target sits on the word as drawn, not where the text was while listening.
        let words = app.textViews["dictatedWords"]
        XCTAssertTrue(words.frame.contains(CGPoint(x: doubt.frame.midX, y: doubt.frame.midY)), "\(doubt.frame) outside \(words.frame)")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "Review"; shot.lifetime = .keepAlways; add(shot)
        doubt.tap()
        let fix = app.buttons["នេះ"]
        XCTAssertTrue(fix.waitForExistence(timeout: 3), "its suggestions replace the top row")
        let picking = XCTAttachment(screenshot: app.screenshot()); picking.name = "Suggestions"; picking.lifetime = .keepAlways; add(picking)
        fix.tap()
        XCTAssertFalse(app.buttons["doubtfulWord"].exists)
        app.buttons["Insert"].tap()

        expectation(for: NSPredicate(format: "value CONTAINS %@", "ថ្ងៃនេះ"), evaluatedWith: field)
        waitForExpectations(timeout: 10)
        XCTAssertFalse(app.buttons["Insert"].exists, "the panel closes once the text is in")
    }

    /// A review replacement stays local and can restore its original word and underline.
    func testReviewCanUndoCorrectionBeforeInsertion() throws {
        let field = dictate("ខ្ញុំចង់ទៅផ្សារថ្ងៃនែះ")
        let doubt = app.buttons["doubtfulWord"]
        XCTAssertTrue(doubt.waitForExistence(timeout: 10))
        doubt.tap()
        app.buttons["នេះ"].tap()
        let undo = app.buttons["undoDictationCorrection"]
        XCTAssertTrue(undo.waitForExistence(timeout: 3))
        let accepted = XCTAttachment(screenshot: app.screenshot())
        accepted.name = "Review with Undo"; accepted.lifetime = .keepAlways; add(accepted)
        undo.tap()
        XCTAssertTrue(doubt.waitForExistence(timeout: 3))
        XCTAssertTrue(app.textViews["dictatedWords"].value as? String == "ខ្ញុំចង់ទៅផ្សារថ្ងៃនែះ")
        let restored = XCTAttachment(screenshot: app.screenshot())
        restored.name = "Original restored"; restored.lifetime = .keepAlways; add(restored)
        app.buttons["Insert"].tap()
        expectation(for: NSPredicate(format: "value CONTAINS %@", "ថ្ងៃនែះ"), evaluatedWith: field)
        waitForExpectations(timeout: 10)
    }

    /// Any word can be picked, not only doubted ones; ✎ brings the Akkhara keys back to type over it,
    /// with their own suggestions, and ✓ inserts the corrected phrase directly.
    func testReviewTypesOverAWord() throws {
        let field = dictate("ខ្ញុំចង់ទៅផ្សារថ្ងៃនែះ")
        XCTAssertTrue(app.buttons["doubtfulWord"].waitForExistence(timeout: 10))
        let plain = app.buttons.matching(identifier: "dictatedWord").matching(NSPredicate(format: "label == 'ថ្ងៃ'")).firstMatch
        XCTAssertTrue(plain.exists, "words nothing doubted can be tapped too")
        plain.tap()
        XCTAssertTrue(app.buttons["editDictatedWord"].waitForExistence(timeout: 3), "a picked word offers ✎")

        app.buttons["doubtfulWord"].tap()
        app.buttons["editDictatedWord"].tap()
        let next = app.keys["Next Layout"]
        XCTAssertTrue(next.waitForExistence(timeout: 3), "the keys come back")
        let editor = app.textViews["dictationEditText"]
        XCTAssertTrue(editor.isHittable, "the dictated phrase remains visible while editing")
        XCTAssertEqual(editor.value as? String, "ខ្ញុំចង់ទៅផ្សារថ្ងៃនែះ")
        XCTAssertLessThanOrEqual(editor.frame.maxY, app.buttons["suggestionBarAction"].frame.minY,
                                 "the phrase stays above the suggestion bar and keys")
        for _ in 0..<3 where !app.keys["ក"].exists { next.tap() }
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "Editing"; shot.lifetime = .keepAlways; add(shot)
        // Typing replaces the selected word.
        for character in "នេ".unicodeScalars { app.keys[String(character)].tap() }
        let pick = app.buttons["នេះ"]
        XCTAssertTrue(pick.waitForExistence(timeout: 3), "the bar suggests for the word being typed")
        pick.tap()
        let typed = XCTAttachment(screenshot: app.screenshot()); typed.name = "Typed"; typed.lifetime = .keepAlways; add(typed)
        app.buttons["dictationEditDone"].tap()
        expectation(for: NSPredicate(format: "value BEGINSWITH %@", "ខ្ញុំចង់ទៅផ្សារថ្ងៃនេះ"), evaluatedWith: field)
        waitForExpectations(timeout: 10)
        XCTAssertFalse(editor.exists, "the editor closes once the text is inserted")
        XCTAssertFalse(app.buttons["Insert"].exists, "validation needs no second confirmation")
    }

    /// A real word the model was unsure of (ទ of ទៅ, nearly ន) is underlined too, offering what it nearly heard (នៅ).
    func testReviewOffersWhatTheModelNearlyHeard() throws {
        let field = dictate("ខ្ញុំចង់ទៅផ្សារ", unsure: "8,1,ន")

        let doubt = app.buttons["doubtfulWord"]
        XCTAssertTrue(doubt.waitForExistence(timeout: 10), "the unsure word is underlined")
        XCTAssertEqual(doubt.label, "ទៅ")
        doubt.tap()
        let nearly = app.buttons["នៅ"]
        XCTAssertTrue(nearly.waitForExistence(timeout: 3), "what the model nearly heard is offered")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "Nearly heard"; shot.lifetime = .keepAlways; add(shot)
        nearly.tap()
        app.buttons["Insert"].tap()

        expectation(for: NSPredicate(format: "value CONTAINS %@", "ចង់នៅផ្សារ"), evaluatedWith: field)
        waitForExpectations(timeout: 10)
    }

    /// Correct sentences go straight in: the model's reading doubts none of their words.
    func testReviewLeavesCorrectSentencesAlone() throws {
        let sentence = "ជួនកាលល្អ ជួនកាលអត់សូវល្អ ថ្ងៃនេះខ្ញុំទៅធ្វើការនៅក្រុមហ៊ុនជាមួយមិត្តភក្តិ"
        let field = dictate(sentence)
        expectation(for: NSPredicate(format: "value CONTAINS %@", sentence), evaluatedWith: field)
        waitForExpectations(timeout: 10)
        XCTAssertFalse(app.buttons["doubtfulWord"].exists)
    }

    /// Two words heard as other real ones (ជូនកើល), the sentence calls for ជួនកាល: the model's reading underlines them together.
    func testReviewDoubtsWordsTheSentenceRulesOut() throws {
        let field = dictate("ជូនកើលល្អ? ជូនកើលអត់សូវល្អ?")

        let doubts = app.buttons.matching(identifier: "doubtfulWord")
        XCTAssertTrue(doubts.firstMatch.waitForExistence(timeout: 10), "the misheard words are underlined")
        XCTAssertEqual(doubts.count, 2, "both, and nothing else")
        XCTAssertEqual(doubts.firstMatch.label, "ជូនកើល")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "Misheard"; shot.lifetime = .keepAlways; add(shot)
        for _ in 0..<2 {
            doubts.firstMatch.tap()
            let fix = app.buttons["ជួនកាល"]
            XCTAssertTrue(fix.waitForExistence(timeout: 3), "the word the sentence calls for is offered")
            fix.tap()
        }
        app.buttons["Insert"].tap()
        expectation(for: NSPredicate(format: "value CONTAINS %@", "ជួនកាលល្អ? ជួនកាលអត់សូវល្អ?"), evaluatedWith: field)
        waitForExpectations(timeout: 10)
    }

    /// A word heard as another that opens alike (គាប់ for ក៏): the model's expected word is offered first.
    func testReviewOffersTheWordTheSentenceExpects() throws {
        _ = dictate("ធ្វើអ្វីគាប់ពិបាកដែរ")

        let doubt = app.buttons["doubtfulWord"]
        XCTAssertTrue(doubt.waitForExistence(timeout: 10), "the misheard word is underlined")
        XCTAssertEqual(doubt.label, "គាប់")
        doubt.tap()
        let fix = app.buttons["ក៏"]
        XCTAssertTrue(fix.waitForExistence(timeout: 3), "the word the sentence expects is offered")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "Expected word"; shot.lifetime = .keepAlways; add(shot)
        XCTAssertLessThan(fix.frame.minX, app.buttons["ចាប់"].exists ? app.buttons["ចាប់"].frame.minX : .infinity, "ahead of the near spellings")
    }

    /// Keeps the keyboard up while it scores tools/dictation_eval.py's transcripts; skipped unless
    /// DICTATION_EVAL is set (TEST_RUNNER_DICTATION_EVAL=1 xcodebuild test …).
    func testHoldKeyboardForDictationEval() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DICTATION_EVAL"] != nil)
        _ = dictate("សួស្តី")
        Thread.sleep(forTimeInterval: 1500)
    }

    func testFinishRecoversResultWithoutNotification() throws {
        let field = dictate("សួស្តី", extraArguments: ["-fakeDictationSilentResult"])
        expectation(for: NSPredicate(format: "value CONTAINS %@", "សួស្តី"), evaluatedWith: field)
        waitForExpectations(timeout: 10)
        XCTAssertFalse(app.buttons["Finish dictation"].exists)
    }

    /// A retained, hidden keyboard must leave the result for the next visible keyboard.
    func testHiddenKeyboardLeavesResultForNextAppearance() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-onboardingSeen", "YES",
                               "-fakeDictation", "-fakeDictationText", "ខ្ញុំចង់ទៅផ្សារថ្ងៃនែះ"]
        app.launch()
        app.buttons["English"].tap()
        let field = app.textViews["tryOut"]
        field.tap()
        let action = app.buttons["suggestionBarAction"]
        for _ in 0..<4 where !action.waitForExistence(timeout: 2) {
            let globe = app.buttons["Next keyboard"]
            if globe.exists { globe.tap() }
        }
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        app.navigationBars["Akkhara Keyboard"].tap()
        XCTAssertFalse(action.waitForExistence(timeout: 2))

        post("com.forcefidele.akkhara-keyboard.test.deliver")
        app.swipeUp()
        app.buttons["Developer"].tap()
        app.buttons["Dictation log"].tap()
        let log = app.staticTexts["dictationLog"]
        XCTAssertTrue(log.waitForExistence(timeout: 5))
        XCTAssertTrue(log.label.contains("delivered "))
        XCTAssertFalse(log.label.contains("result taken:"), "a hidden keyboard stole the result")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.swipeDown()
        field.tap()
        let doubt = app.buttons["doubtfulWord"]
        XCTAssertTrue(doubt.waitForExistence(timeout: 10))
        doubt.tap()
        app.buttons["នេះ"].tap()
        app.buttons["Insert"].tap()
        expectation(for: NSPredicate(format: "value CONTAINS %@", "ថ្ងៃនេះ"), evaluatedWith: field)
        waitForExpectations(timeout: 10)
    }

    func testSeparateRecordingsCanInsertTheSameText() throws {
        let field = dictate("សួស្តី")
        expectation(for: NSPredicate(format: "value CONTAINS %@", "សួស្តី"), evaluatedWith: field)
        waitForExpectations(timeout: 10)
        post("com.forcefidele.akkhara-keyboard.test.listening")
        let finish = app.buttons["Finish dictation"]
        XCTAssertTrue(finish.waitForExistence(timeout: 5))
        finish.tap()
        expectation(for: NSPredicate(format: "value CONTAINS %@", "សួស្តីសួស្តី"), evaluatedWith: field)
        waitForExpectations(timeout: 10)
    }

    /// Dictates through the fake app, finishes from the keyboard, and returns the host field.
    private func dictate(_ text: String, unsure: String? = nil, extraArguments: [String] = []) -> XCUIElement {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-onboardingSeen", "YES", "-fakeDictation",
                               "-fakeDictationText", text] + (unsure.map { ["-fakeDictationUnsure", $0] } ?? []) + extraArguments
        app.launch()
        app.buttons["English"].tap()
        let field = app.textViews["tryOut"]
        field.tap()
        let action = app.buttons["suggestionBarAction"]
        for _ in 0..<4 where !action.waitForExistence(timeout: 2) {
            let globe = app.buttons["Next keyboard"]
            if globe.exists { globe.tap() }
        }
        XCTAssertTrue(action.waitForExistence(timeout: 5))

        post("com.forcefidele.akkhara-keyboard.test.listening")
        let pill = app.buttons["Finish dictation"]
        XCTAssertTrue(pill.waitForExistence(timeout: 5))
        pill.tap()
        return field
    }

    /// Coming back to the app after the keyboard's mic opened it shows the app, not the swipe screen.
    func testSwipeScreenIsGoneOnceTheAppIsLeft() throws {
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-onboardingSeen", "YES"]
        app.launch()
        app.buttons["English"].tap()
        XCUIDevice.shared.system.open(URL(string: "akkhara-keyboard://dictate")!)
        let open = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"]
        if open.waitForExistence(timeout: 3) { open.tap() }
        let flow = app.descendants(matching: .any)["dictationFlow"]
        try XCTSkipUnless(flow.waitForExistence(timeout: 10), "needs the Khmer model installed in the simulator")
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 1)
        app.activate()
        XCTAssertTrue(app.buttons["openDictation"].waitForExistence(timeout: 5), "the app's own screen is back")
        XCTAssertFalse(flow.exists)
    }
}
