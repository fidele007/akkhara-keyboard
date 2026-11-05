import XCTest

/// Holding a suggestion offers its other cases. The first letter is auto-capitalized, so
/// "Hello" is offered as ALL CAPS and lowercase, not as Capitalize.
final class WordMenuUITests: XCTestCase {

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

    func testHoldingASuggestionOffersItsCases() {
        let (app, field) = openKeyboard()
        for letter in "hello" {
            let lower = app.keys[String(letter)], upper = app.keys[String(letter).uppercased()]
            (lower.waitForExistence(timeout: 3) ? lower : upper).tap()
        }
        // The typed word shows in quotes when the next space would correct it.
        let word = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'hello'")).firstMatch
        XCTAssertTrue(word.waitForExistence(timeout: 5))
        word.press(forDuration: 1.2)
        let allCaps = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'ALL CAPS'")).firstMatch
        XCTAssertTrue(allCaps.waitForExistence(timeout: 5))
        add(XCTAttachment(screenshot: XCUIScreen.main.screenshot()))
        allCaps.tap()
        let text = ((field.value as? String) ?? "").trimmingCharacters(in: .whitespaces)
        XCTAssertEqual(text, "HELLO")
    }

    /// A word the keyboard learned (an unknown word is learned from its second use) can be forgotten from its menu.
    func testALearnedWordCanBeForgotten() {
        let (app, _) = openKeyboard()
        func type(_ text: String) {
            for letter in text {
                if letter == " " { app.keys["Space"].tap(); continue }
                let lower = app.keys[String(letter)], upper = app.keys[String(letter).uppercased()]
                (lower.waitForExistence(timeout: 3) ? lower : upper).tap()
            }
        }
        type("zyxqw zyxqw zyxqw zyxqw")
        let word = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'zyxqw'")).firstMatch
        XCTAssertTrue(word.waitForExistence(timeout: 5))
        word.press(forDuration: 1.2)
        let forget = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Forget'")).firstMatch
        XCTAssertTrue(forget.waitForExistence(timeout: 5), "a learned word offers Forget")
        forget.tap()
        word.press(forDuration: 1.2)
        XCTAssertFalse(forget.waitForExistence(timeout: 3), "a forgotten word no longer offers Forget")
    }
}
