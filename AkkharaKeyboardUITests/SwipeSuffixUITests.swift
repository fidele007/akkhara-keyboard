import XCTest

/// A tap where a swipe lifted adds a letter to the swiped word ("as" + s → "too").
/// Needs swipe typing on in the App Group (`key_swipe_mode`).
final class SwipeSuffixUITests: XCTestCase {

    private func openKeyboard() -> (app: XCUIApplication, field: XCUIElement) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-onboardingSeen", "YES"]
        app.launch()
        let field = app.textViews["tryOut"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        let ours = app.keys["Next Layout"]
        for _ in 0..<5 where !ours.waitForExistence(timeout: 2) { app.buttons["Next keyboard"].tap() }
        XCTAssertTrue(ours.exists)
        for _ in 0..<3 where !(app.keys["q"].exists || app.keys["Q"].exists) { ours.tap() }
        return (app, field)
    }

    /// The letter's key in whichever case the keyboard shows, once it has.
    private func key(_ app: XCUIApplication, _ letter: String) -> XCUIElement {
        let lower = app.keys[letter], upper = app.keys[letter.uppercased()]
        for _ in 0..<10 where !lower.exists && !upper.exists { _ = lower.waitForExistence(timeout: 0.5) }
        return lower.exists ? lower : upper
    }

    /// The field's text once it reads `expected`, or what it holds after a few seconds.
    private func text(of field: XCUIElement, settlingOn expected: String) -> String {
        var text = ""
        for _ in 0..<12 {
            text = ((field.value as? String) ?? "").lowercased().trimmingCharacters(in: .whitespaces)
            if text == expected { break }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return text
    }

    func testTapAtTheLiftSpotPinsTheLastLetter() {
        let (app, field) = openKeyboard()
        // A fixed point: the key's label changes case once the swipe turns shift off.
        let frame = key(app, "o").frame
        let o = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY))
        key(app, "t").press(forDuration: 0.05, thenDragTo: key(app, "o"))
        o.tap()
        let result = text(of: field, settlingOn: "too")
        add(XCTAttachment(screenshot: XCUIScreen.main.screenshot()))
        XCTAssertEqual(result, "too")
    }

    func testTheSwipeAloneStaysAsDecoded() {
        let (app, field) = openKeyboard()
        key(app, "t").press(forDuration: 0.05, thenDragTo: key(app, "o"))
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(text(of: field, settlingOn: "to"), "to")
    }

    func testALateTapStartsANewWord() {
        let (app, field) = openKeyboard()
        key(app, "t").press(forDuration: 0.05, thenDragTo: key(app, "o"))
        Thread.sleep(forTimeInterval: 1)
        key(app, "o").tap()
        XCTAssertEqual(text(of: field, settlingOn: "to o"), "to o")
    }

    /// Pausing on the last key before lifting types its letter twice ("to" → "too").
    func testPausingOnTheLastKeyDoublesIt() {
        let (app, field) = openKeyboard()
        key(app, "t").press(forDuration: 0.05, thenDragTo: key(app, "o"), withVelocity: .default, thenHoldForDuration: 0.7)
        XCTAssertEqual(text(of: field, settlingOn: "too"), "too")
    }
}
