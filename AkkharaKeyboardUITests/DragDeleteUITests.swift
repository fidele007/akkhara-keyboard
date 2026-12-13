import XCTest

final class DragDeleteUITests: XCTestCase {
    private func openKeyboard() -> (XCUIApplication, XCUIElement) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-onboardingSeen", "YES"]
        app.launch()
        app.buttons["English"].tap()
        let field = app.textViews["tryOut"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        let ours = app.keys["Next Layout"]
        for _ in 0..<5 where !ours.waitForExistence(timeout: 2) { app.buttons["Next keyboard"].tap() }
        XCTAssertTrue(ours.exists, app.debugDescription)
        for _ in 0..<3 where !(app.keys["q"].exists || app.keys["Q"].exists) { ours.tap() }
        return (app, field)
    }

    func testDragDeletesCharacters() {
        let (app, field) = openKeyboard()
        for c in "abcdef" {
            let lower = app.keys[String(c)], upper = app.keys[String(c).uppercased()]
            (lower.exists ? lower : upper).tap()
        }
        XCTAssertEqual((field.value as? String)?.lowercased(), "abcdef")
        let delete = app.keys["Delete"]
        XCTAssertTrue(delete.exists, app.keys.allElementsBoundByIndex.map(\.label).description)
        let start = delete.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let left = start.withOffset(CGVector(dx: -37, dy: 0))
        start.press(forDuration: 0.05, thenDragTo: left)
        XCTAssertEqual((field.value as? String)?.lowercased(), "abc")
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "character-drag-delete-ios"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        // The same short drag deletes three more characters.
        start.press(forDuration: 0.05, thenDragTo: left, withVelocity: .slow, thenHoldForDuration: 0)
        XCTAssertEqual(field.value as? String, "")
    }

    func testDragDeletesFromEmojiSearch() {
        let (app, field) = openKeyboard()
        (app.keys["q"].exists ? app.keys["q"] : app.keys["Q"]).tap()
        let hostText = field.value as? String
        app.keys["Emoji"].tap()
        let search = app.searchFields.firstMatch
        search.tap()
        for letter in "cat" {
            app.keys[String(letter)].tap()
        }
        XCTAssertEqual(search.value as? String, "cat")

        let start = app.keys["Delete"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -25, dy: 0)))

        XCTAssertEqual(search.value as? String, "c")
        XCTAssertEqual(field.value as? String, hostText)
    }
}
