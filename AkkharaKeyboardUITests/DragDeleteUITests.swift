import XCTest

final class DragDeleteUITests: XCTestCase {
    func testDragDeletesCharacters() {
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
}
