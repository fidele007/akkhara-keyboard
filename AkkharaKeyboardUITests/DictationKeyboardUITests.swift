import XCTest

/// The keyboard's side of dictation, against the app's FakeDictationSession (-fakeDictation):
/// the panel shows, the pill finishes, and the delivered text lands in the field.
final class DictationKeyboardUITests: XCTestCase {
    private var app: XCUIApplication!

    private func post(_ name: String) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName(name as CFString), nil, nil, true)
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
        let a = pill.screenshot().pngRepresentation
        Thread.sleep(forTimeInterval: 0.4)
        XCTAssertNotEqual(a, pill.screenshot().pngRepresentation)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "Listening"; shot.lifetime = .keepAlways; add(shot)

        pill.tap()
        // The fake app answers finish with a second of processing, then the text.

        let predicate = NSPredicate(format: "value CONTAINS %@", "សួស្តី")
        expectation(for: predicate, evaluatedWith: field)
        waitForExpectations(timeout: 10)
        XCTAssertFalse(pill.waitForExistence(timeout: 2), "the panel closes once the text is delivered")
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
